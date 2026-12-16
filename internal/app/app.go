// Package app is the single facade that the console and cobra commands both use.
// Every user-visible action (start, stop, set egress, ...) lives here.
//
// v4 进程模型：relay/DNS 都是进程内服务，不再有外部引擎。
//   - `gateway start`  spawn 一个脱离终端的 `gateway run` 守护进程后返回
//   - `gateway run`    守护主体：防火墙 → DNS → relay → loopback API → 阻塞
//   - 配置变更         写盘 + POST /api/reload；守护进程同时轮询 mtime 兜底
package app

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net"
	"net/netip"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/tght/lan-proxy-gateway/internal/config"
	"github.com/tght/lan-proxy-gateway/internal/dns"
	"github.com/tght/lan-proxy-gateway/internal/firewall"
	"github.com/tght/lan-proxy-gateway/internal/gateway"
	"github.com/tght/lan-proxy-gateway/internal/platform"
	"github.com/tght/lan-proxy-gateway/internal/relay"
)

// App wires together config, gateway and platform; daemon-side services
// (relay/dns/api) exist only inside the `run` process.
type App struct {
	Cfg     *config.Config
	Paths   config.Paths
	Gateway *gateway.Gateway
	Plat    platform.Platform

	// cfgMu guards Cfg against daemon goroutines (config watcher, API
	// handlers, supervisor) swapping/reading it concurrently. CLI/console
	// processes are effectively single-threaded but use the accessors too.
	cfgMu           sync.RWMutex
	health          *healthState
	directHealth    *healthState
	proxyHealthHook func(bool)
	supervisorOnce  sync.Once
}

func (a *App) setProxyHealthHook(fn func(bool)) {
	a.cfgMu.Lock()
	defer a.cfgMu.Unlock()
	a.proxyHealthHook = fn
}

func (a *App) notifyProxyHealth(ok bool) {
	a.cfgMu.RLock()
	fn := a.proxyHealthHook
	a.cfgMu.RUnlock()
	if fn != nil {
		fn(ok)
	}
}

// getCfg returns the current config under read lock (daemon-safe).
func (a *App) getCfg() *config.Config {
	a.cfgMu.RLock()
	defer a.cfgMu.RUnlock()
	return a.Cfg
}

// setCfg swaps the live config (daemon hot-apply path).
func (a *App) setCfg(cfg *config.Config) {
	a.cfgMu.Lock()
	defer a.cfgMu.Unlock()
	a.Cfg = cfg
}

// New builds an App. It loads the config from disk; if missing, it returns one
// populated with defaults (so TUI / CLI can walk the user through install).
func New() (*App, error) {
	cfg, paths, err := config.Load()
	if errors.Is(err, config.ErrNotConfigured) {
		cfg = config.Default()
	} else if err != nil {
		return nil, err
	}
	gw := gateway.New()
	gw.SetStatePath(paths.StateFile)
	return &App{
		Cfg:          cfg,
		Paths:        paths,
		Gateway:      gw,
		Plat:         platform.Current(),
		health:       &healthState{healthy: true},
		directHealth: &healthState{healthy: true},
	}, nil
}

// Configured reports whether gateway.yaml exists on disk.
func (a *App) Configured() bool {
	_, err := config.LoadFrom(a.Paths.ConfigFile)
	return err == nil
}

// Save persists the current config.
func (a *App) Save() error {
	return config.Save(a.Cfg, a.Paths.ConfigFile)
}

// ---------- egress facade ----------

// SetEgress validates and saves a new egress config. When switching to proxy
// mode the upstream proxy is probed first (unless probe=false); a failed probe
// aborts the change. If the daemon is running it picks the change up live.
func (a *App) SetEgress(ctx context.Context, e config.EgressConfig, probe bool) error {
	next := *a.Cfg
	if e.Upstreams == nil && len(a.Cfg.Egress.Upstreams) > 0 {
		e.Upstreams = slices.Clone(a.Cfg.Egress.Upstreams)
	}
	if e.UpstreamGroups == nil && len(a.Cfg.Egress.UpstreamGroups) > 0 {
		e.UpstreamGroups = slices.Clone(a.Cfg.Egress.UpstreamGroups)
	}
	next.Egress = e
	config.Normalize(&next)
	if err := config.Validate(&next); err != nil {
		return err
	}
	if probe && e.Mode == config.EgressProxy {
		d, err := buildDialer(e)
		if err != nil {
			return err
		}
		probeCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
		defer cancel()
		if err := relay.Probe(probeCtx, d, probeTarget); err != nil {
			return fmt.Errorf("上游代理连通性测试失败: %w", err)
		}
	}
	a.Cfg.Egress = next.Egress
	if err := a.Save(); err != nil {
		return err
	}
	a.pokeReload()
	return nil
}

// SetProxyFailAction updates proxy_failure.action (direct | reject | keep-proxy)
// and notifies the running daemon to hot-apply it.
func (a *App) SetProxyFailAction(action string) error {
	action = strings.ToLower(strings.TrimSpace(action))
	if action == "" {
		action = config.ProxyFailDirect
	}
	_, err := a.updateConfig(func(next *config.Config) (bool, error) {
		next.ProxyFailure.Action = action
		return true, nil
	})
	if err != nil {
		return err
	}
	a.pokeReload()
	return nil
}

// SetRoutingRules replaces the latest rules while preserving other settings.
func (a *App) SetRoutingRules(rules []config.RoutingRule) error {
	return a.setRoutingRules(rules, nil, false)
}

// SetRoutingRulesIfUnchanged compares and saves under the same disk lock used
// by automatic learning and all config writers. Empty expected is meaningful.
func (a *App) SetRoutingRulesIfUnchanged(rules, expected []config.RoutingRule) error {
	return a.setRoutingRules(rules, expected, true)
}

func (a *App) setRoutingRules(rules, expected []config.RoutingRule, conditional bool) error {
	_, err := a.updateConfig(func(next *config.Config) (bool, error) {
		if conditional && !slices.Equal(expected, next.Routing.Rules) {
			return false, fmt.Errorf("规则在保存前再次更新，未覆盖最新配置；请查看差异并重试")
		}
		next.Routing.Rules = slices.Clone(rules)
		return true, nil
	})
	if err != nil {
		return err
	}
	a.pokeReload()
	return nil
}

// updateConfig serializes in-process state with the cross-process transaction.
func (a *App) updateConfig(edit func(*config.Config) (bool, error)) (bool, error) {
	a.cfgMu.Lock()
	defer a.cfgMu.Unlock()
	changed := false
	next, err := config.Update(a.Paths.ConfigFile, func(cfg *config.Config) (bool, error) {
		var err error
		changed, err = edit(cfg)
		return changed, err
	})
	if err != nil {
		return false, err
	}
	a.Cfg = next
	return changed, nil
}

// PromoteLearnedDirectRule appends a learned direct rule unless already covered.
func (a *App) PromoteLearnedDirectRule(host string) (bool, error) {
	return a.updateConfig(func(next *config.Config) (bool, error) {
		for _, r := range next.Routing.Rules {
			if r.Learned && r.Action != config.EgressDirect {
				continue
			}
			if (r.Type == config.RuleDomain && host == r.Value) ||
				(r.Type == config.RuleDomainSuffix && (host == r.Value || strings.HasSuffix(host, "."+r.Value))) {
				return false, nil
			}
		}
		next.Routing.Rules = append(next.Routing.Rules, config.RoutingRule{
			Type: config.RuleDomain, Value: host, Action: config.EgressDirect, Group: learnedGroupName(host), Learned: true})
		return true, nil
	})
}

// PromoteLearnedProxyRule rechecks coverage in the latest disk configuration,
// so a daemon snapshot cannot overwrite a just-saved manual edit.
func (a *App) PromoteLearnedProxyRule(host string) (bool, error) {
	host = strings.ToLower(strings.TrimSuffix(strings.TrimSpace(host), "."))
	if host == "" {
		return false, nil
	}
	if _, err := netip.ParseAddr(host); err == nil {
		return false, nil
	}
	return a.updateConfig(func(next *config.Config) (bool, error) {
		if next.Egress.Mode != config.EgressProxy {
			return false, nil
		}
		for _, r := range next.Routing.Rules {
			value := strings.ToLower(strings.Trim(r.Value, "."))
			if (r.Type == config.RuleDomain && host == value) ||
				(r.Type == config.RuleDomainSuffix && (host == value || strings.HasSuffix(host, "."+value))) {
				return false, nil
			}
		}
		next.Routing.Rules = append(next.Routing.Rules, config.RoutingRule{
			Type: config.RuleDomain, Value: host, Action: config.EgressProxy, Group: learnedGroupName(host), Learned: true})
		return true, nil
	})
}

// learnedGroupName returns a sub-grouped name for auto-learned rules based
// on the service classification. Known services get "自动学习 · YouTube" etc.;
// unrecognised domains fall into the generic "自动学习" bucket.
func learnedGroupName(host string) string {
	svc := relay.ClassifyService(host)
	// Known services return a clean label (e.g. "YouTube") without dots.
	// Unknown domains return an eTLD+1 string (e.g. "example.com") or the
	// raw host — both contain a dot. Group those into the generic bucket.
	if strings.Contains(svc, ".") || svc == "未知目标" || svc == "未解析域名" {
		return "自动学习"
	}
	return "自动学习 · " + svc
}

// migrateLearnedGroups reclassifies existing learned rules that sit in the
// legacy flat "自动学习" group into service-specific sub-groups. Idempotent.
func (a *App) migrateLearnedGroups() {
	_, _ = a.updateConfig(func(next *config.Config) (bool, error) {
		changed := false
		for i := range next.Routing.Rules {
			r := &next.Routing.Rules[i]
			if !r.Learned || r.Group != "自动学习" {
				continue
			}
			if g := learnedGroupName(r.Value); g != "自动学习" {
				r.Group = g
				changed = true
			}
		}
		return changed, nil
	})
}

// RemoveLearnedDirectRule preserves manual edits committed by other processes.
func (a *App) RemoveLearnedDirectRule(host string) (bool, error) {
	changed, err := a.updateConfig(func(next *config.Config) (bool, error) {
		before := len(next.Routing.Rules)
		next.Routing.Rules = slices.DeleteFunc(next.Routing.Rules, func(r config.RoutingRule) bool {
			return r.Learned && r.Action == config.EgressDirect &&
				((r.Type == config.RuleDomain && host == r.Value) ||
					(r.Type == config.RuleDomainSuffix && (host == r.Value || strings.HasSuffix(host, "."+r.Value))))
		})
		return len(next.Routing.Rules) != before, nil
	})
	if err == nil && changed {
		a.pokeReload()
	}
	return changed, err
}

// TestEgress probes the currently configured egress end-to-end.
func (a *App) TestEgress(ctx context.Context) error {
	return a.TestEgressConfig(ctx, a.Cfg.Egress)
}

// TestEgressConfig probes a candidate egress config without saving it.
func (a *App) TestEgressConfig(ctx context.Context, e config.EgressConfig) error {
	d, err := buildDialer(e)
	if err != nil {
		return err
	}
	probeCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	return relay.Probe(probeCtx, d, egressProbeTarget(e.Mode))
}

// pokeReload asks a running daemon to re-read the config; best-effort.
func (a *App) pokeReload() {
	if !a.Running() {
		return
	}
	_ = apiClient(a.Cfg.Runtime.APIPort, a.Paths.ConfigFile).Reload(context.Background())
}

// ---------- shared helpers ----------

// probeTarget is the connectivity probe endpoint (HTTP) used for egress checks.
const probeTarget = "www.apple.com:80"

const directProbeTarget = "www.baidu.com:80"

func egressProbeTarget(mode string) string {
	if mode == config.EgressProxy {
		return probeTarget
	}
	return directProbeTarget
}

// buildDialer constructs the egress dialer for a config.
func buildDialer(e config.EgressConfig) (relay.Dialer, error) {
	const timeout = 15 * time.Second
	if e.Mode != config.EgressProxy {
		return relay.NewDirectDialer(timeout), nil
	}
	p := e.Proxy
	addr := net.JoinHostPort(p.Host, strconv.Itoa(p.Port))
	switch p.Type {
	case config.ProxyTypeSOCKS5:
		return relay.NewSOCKS5Dialer(addr, p.Username, p.Password, timeout), nil
	case config.ProxyTypeHTTP:
		return relay.NewHTTPConnectDialer(addr, p.Username, p.Password, timeout), nil
	default:
		return nil, fmt.Errorf("不支持的代理类型: %q", p.Type)
	}
}

// firewallConfig derives the desired firewall rule set from the config.
func firewallConfig(cfg *config.Config) firewall.Config {
	return firewallConfigWithFakeIPRange(cfg, cfg.Runtime.FakeIPRange)
}

func firewallConfigWithFakeIPRange(cfg *config.Config, fakeIPRange string) firewall.Config {
	proxy := cfg.Egress.Mode == config.EgressProxy
	var blockedSources []string
	for _, rule := range cfg.Routing.Rules {
		if rule.Type == config.RuleSrcIP && rule.Action == config.RouteReject {
			blockedSources = append(blockedSources, rule.Value)
		}
	}
	if fakeIPRange == "" {
		fakeIPRange = cfg.Runtime.FakeIPRange
	}
	fwCfg := firewall.Config{
		Hotspot:          cfg.Gateway.AccessMode == "hotspot",
		RedirPort:        cfg.Runtime.RedirPort,
		DNSPort:          cfg.DNS.Port,
		DNSEnabled:       cfg.DNS.Enabled,
		DNSLocalRedirect: cfg.DNS.Enabled && cfg.DNS.Port != 53,
		// Relay TCP in both modes. On a single-interface macOS gateway, pf NAT
		// does not translate packets that enter and leave on the same interface,
		// so kernel-forwarded direct connections never receive replies.
		TCPRedirect: true,
		// UDP fake-IP redirect: in proxy mode, DNS returns fake IPs which break
		// UDP connectivity (game voice, etc). The UDP relay resolves them back
		// to real destinations and forwards directly.
		UDPFakeIPRedir: proxy && cfg.DNS.FakeIP,
		UDPRedirPort:   cfg.Runtime.UDPRedirPort,
		FakeIPRange:    fakeIPRange,
		DNSHijack:      cfg.DNS.Enabled && cfg.DNS.Hijack,
		QUICBlock:      proxy && cfg.QUICBlock,
		BlockedSources: blockedSources,
		IPv6Block:      cfg.IPv6Policy == config.IPv6PolicyBlock,
		LANCIDRs:       cfg.Gateway.LANCIDRs,
		ExcludeCIDRs:   cfg.Gateway.ExcludeCIDRs,
	}
	if cfg.Gateway.LANInterface != "" {
		fwCfg.Iface = cfg.Gateway.LANInterface
	}
	return fwCfg
}

// dnsOptions derives the DNS server options from the config.
func dnsOptions(cfg *config.Config, cachePath string, logger *slog.Logger) dns.Options {
	return dnsOptionsWithFakeIPRange(cfg, cfg.Runtime.FakeIPRange, cachePath, logger)
}

func dnsOptionsWithFakeIPRange(cfg *config.Config, fakeIPRange, cachePath string, logger *slog.Logger) dns.Options {
	if fakeIPRange == "" {
		fakeIPRange = cfg.Runtime.FakeIPRange
	}
	fakeRange, _ := netip.ParsePrefix(fakeIPRange)
	return dns.Options{
		Addr:          net.JoinHostPort("", strconv.Itoa(cfg.DNS.Port)),
		Upstreams:     cfg.DNS.Upstreams,
		FakeIPRange:   fakeRange,
		FakeIPEnabled: cfg.Egress.Mode == config.EgressProxy && cfg.DNS.FakeIP,
		FakeIPFilter:  cfg.DNS.FakeIPFilter,
		CachePath:     cachePath,
		Logger:        logger,
	}
}

// ---------- status ----------

// Status is a read-only snapshot for UI rendering and `gateway status --json`.
type Status struct {
	AccessMode       string                  `json:"access_mode"`
	HTTPProxy        HTTPProxyStatus         `json:"http_proxy"`
	LocalSystemProxy *LocalSystemProxyStatus `json:"local_system_proxy,omitempty"`
	Configured       bool                    `json:"configured"`
	Running          bool                    `json:"running"`
	Egress           string                  `json:"egress"`
	Proxy            string                  `json:"proxy,omitempty"` // "socks5 127.0.0.1:7897" when egress=proxy
	Upstreams        []UpstreamStatus        `json:"upstreams,omitempty"`
	UpstreamGroups   []UpstreamGroupStatus   `json:"upstream_groups,omitempty"`
	Routing          []config.RoutingRule    `json:"routing"`
	DNS              DNSStatus               `json:"dns"`
	QUICBlock        bool                    `json:"quic_block"`
	IPv6Policy       string                  `json:"ipv6_policy,omitempty"`
	ProxyFailAction  string                  `json:"proxy_fail_action,omitempty"`
	Gateway          gateway.Status          `json:"gateway"`
	Ports            PortsStatus             `json:"ports"`
	ConfigFile       string                  `json:"config_file"`
	LogFile          string                  `json:"log_file"`
}

type HTTPProxyStatus struct {
	Enabled       bool     `json:"enabled"`
	Port          int      `json:"port"`
	Auth          string   `json:"auth"`
	Username      string   `json:"username"`
	PasswordSet   bool     `json:"password_set"`
	AuthBypassIPs []string `json:"auth_bypass_ips,omitempty"`
}

func (a *App) HTTPProxyStatus() HTTPProxyStatus {
	p := a.getCfg().HTTPProxy
	return HTTPProxyStatus{Enabled: p.Enabled, Port: p.Port, Auth: p.Auth, Username: p.Username, PasswordSet: p.Password != "", AuthBypassIPs: append([]string(nil), p.AuthBypassIPs...)}
}

type DNSStatus struct {
	Enabled bool `json:"enabled"`
	Port    int  `json:"port"`
	Hijack  bool `json:"hijack"`
	FakeIP  bool `json:"fake_ip"`
}

type PortsStatus struct {
	Redir    int `json:"redir"`
	UDPRedir int `json:"udp_redir"`
	API      int `json:"api"`
	DNS      int `json:"dns"`
}

// Status returns the current runtime status (no blocking network calls).
func (a *App) Status() Status {
	gs, _ := a.Gateway.Status()
	localProxy := a.LocalSystemProxyStatus()
	st := Status{
		AccessMode:       a.Cfg.Gateway.AccessMode,
		HTTPProxy:        a.HTTPProxyStatus(),
		LocalSystemProxy: &localProxy,
		Configured:       a.Configured(),
		Running:          a.Running(),
		Egress:           a.Cfg.Egress.Mode,
		Upstreams:        a.UpstreamStatuses(),
		UpstreamGroups:   a.UpstreamGroupStatuses(),
		Routing:          append([]config.RoutingRule{}, a.Cfg.Routing.Rules...),
		DNS: DNSStatus{
			Enabled: a.Cfg.DNS.Enabled,
			Port:    a.Cfg.DNS.Port,
			Hijack:  a.Cfg.DNS.Hijack,
			FakeIP:  a.Cfg.DNS.FakeIP && a.Cfg.Egress.Mode == config.EgressProxy,
		},
		QUICBlock:       a.Cfg.QUICBlock && a.Cfg.Egress.Mode == config.EgressProxy,
		IPv6Policy:      a.Cfg.IPv6Policy,
		ProxyFailAction: a.Cfg.ProxyFailure.Action,
		Gateway:         gs,
		Ports: PortsStatus{
			Redir:    a.Cfg.Runtime.RedirPort,
			UDPRedir: a.Cfg.Runtime.UDPRedirPort,
			API:      a.Cfg.Runtime.APIPort,
			DNS:      a.Cfg.DNS.Port,
		},
		ConfigFile: a.Paths.ConfigFile,
		LogFile:    a.Paths.LogFile,
	}
	if a.Cfg.Egress.Mode == config.EgressProxy {
		p := a.Cfg.Egress.Proxy
		st.Proxy = fmt.Sprintf("%s %s:%d", p.Type, p.Host, p.Port)
	}
	return st
}

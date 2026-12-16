package config

import (
	"crypto/sha256"
	"errors"
	"fmt"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"time"

	"gopkg.in/yaml.v3"
)

// ErrNotConfigured is returned when no usable config exists (missing file,
// or a legacy config that was backed up and needs re-onboarding).
var ErrNotConfigured = errors.New("gateway.yaml not found; run `gateway install` first")

// Paths resolves the runtime directory and well-known file paths.
type Paths struct {
	Root            string // ~/.config/lan-proxy-gateway on unix
	ConfigFile      string // Root/gateway.yaml
	LogFile         string // Root/gateway.log (daemon log)
	PIDFile         string // Root/gateway.pid (daemon pid)
	StateFile       string // Root/runtime.state (firewall/ipforward rollback)
	FakeIPCacheFile string // Root/fakeip-cache.json (restart-safe DNS mappings)
}

// ResolvePaths returns the default paths for this platform and user.
//
// When invoked via sudo we still want to write into the calling user's home
// (not /root), so the user can read/delete their config normally afterwards.
func ResolvePaths() (Paths, error) {
	home := SudoUserHome()
	if home == "" {
		h, err := os.UserHomeDir()
		if err != nil {
			return Paths{}, fmt.Errorf("locate home directory: %w", err)
		}
		home = h
	}
	var root string
	if xdg := os.Getenv("XDG_CONFIG_HOME"); xdg != "" {
		root = filepath.Join(xdg, "lan-proxy-gateway")
	} else {
		root = filepath.Join(home, ".config", "lan-proxy-gateway")
	}
	return Paths{
		Root:            root,
		ConfigFile:      filepath.Join(root, "gateway.yaml"),
		LogFile:         filepath.Join(root, "gateway.log"),
		PIDFile:         filepath.Join(root, "gateway.pid"),
		StateFile:       filepath.Join(root, "runtime.state"),
		FakeIPCacheFile: filepath.Join(root, "fakeip-cache.json"),
	}, nil
}

// Load reads gateway.yaml from disk. A legacy (pre-v4) config is backed up
// and reported as ErrNotConfigured so onboarding re-runs.
func Load() (*Config, Paths, error) {
	paths, err := ResolvePaths()
	if err != nil {
		return nil, paths, err
	}
	cfg, err := loadFrom(paths.ConfigFile)
	if err != nil {
		return nil, paths, err
	}
	return cfg, paths, nil
}

// LoadFrom is the silent variant — suitable for Configured() probes.
func LoadFrom(path string) (*Config, error) {
	return loadFrom(path)
}

func loadFrom(path string) (*Config, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		if os.IsNotExist(err) {
			return nil, ErrNotConfigured
		}
		return nil, fmt.Errorf("read %s: %w", path, err)
	}
	cfg, err := parseFile(path, data)
	if err == nil {
		cfg.sourcePath, _ = filepath.Abs(path)
		cfg.sourceHash = sha256.Sum256(data)
	}
	return cfg, err
}

// Parse converts raw v4 YAML into Config. Preferred for in-memory tests.
func Parse(data []byte) (*Config, error) {
	var probe struct {
		Version int `yaml:"version"`
	}
	if err := yaml.Unmarshal(data, &probe); err != nil {
		return nil, fmt.Errorf("parse gateway.yaml: %w", err)
	}
	if probe.Version < Version {
		return nil, fmt.Errorf("配置文件版本过旧(version=%d)，v4 需要重新初始化", probe.Version)
	}
	cfg := Default()
	// Presets seed new configurations only; absent/empty rules and omitted HTTP
	// proxy sections in older saved files stay conservative.
	cfg.Routing.Rules = nil
	cfg.HTTPProxy.Enabled = false
	cfg.HTTPProxy.LocalSystemProxy = nil
	cfg.HTTPProxy.SystemProxyGuard = nil
	if err := yaml.Unmarshal(data, cfg); err != nil {
		return nil, fmt.Errorf("parse gateway.yaml: %w", err)
	}
	Normalize(cfg)
	if err := Validate(cfg); err != nil {
		return nil, err
	}
	return cfg, nil
}

// parseFile detects legacy configs, backs them up, and parses v4.
func parseFile(path string, data []byte) (*Config, error) {
	var probe struct {
		Version int `yaml:"version"`
	}
	_ = yaml.Unmarshal(data, &probe)

	legacy := probe.Version < Version
	if !legacy {
		// versionless or foreign keys from the mihomo era also count as legacy
		var raw map[string]any
		if err := yaml.Unmarshal(data, &raw); err == nil {
			_, hasSource := raw["source"]
			_, hasTraffic := raw["traffic"]
			legacy = hasSource || hasTraffic
		}
	}
	if legacy {
		bak, err := backupLegacy(path)
		if err != nil {
			return nil, fmt.Errorf("检测到旧版配置但备份失败: %w", err)
		}
		fmt.Fprintf(os.Stderr, "检测到旧版配置，已备份到 %s\nv4 是全新架构，请重新完成初始化向导。\n", bak)
		return nil, ErrNotConfigured
	}
	return Parse(data)
}

// backupLegacy renames path to path.pre-v4.bak (timestamped suffix on collision).
func backupLegacy(path string) (string, error) {
	bak := path + ".pre-v4.bak"
	if _, err := os.Stat(bak); err == nil {
		bak = path + ".pre-v4.bak." + time.Now().Format("20060102150405")
	}
	if err := os.Rename(path, bak); err != nil {
		return "", err
	}
	return bak, nil
}

// Normalize fills in missing defaults so downstream code can rely on invariants.
func Normalize(cfg *Config) {
	if cfg.HTTPProxy.Port == 0 {
		cfg.HTTPProxy.Port = 17894
	}
	if cfg.HTTPProxy.Auth == "" {
		cfg.HTTPProxy.Auth = "none"
	}
	if cfg.HTTPProxy.Auth == "none" {
		cfg.HTTPProxy.Username = ""
		cfg.HTTPProxy.Password = ""
	}
	if cfg.Version == 0 {
		cfg.Version = Version
	}
	if cfg.Egress.Mode == "" {
		cfg.Egress.Mode = EgressDirect
	}
	if cfg.Egress.Proxy.Type == "" {
		cfg.Egress.Proxy.Type = ProxyTypeSOCKS5
	}
	if cfg.Egress.Proxy.Host == "" {
		cfg.Egress.Proxy.Host = "127.0.0.1"
	}
	if cfg.Egress.Proxy.Port == 0 {
		cfg.Egress.Proxy.Port = 7897
	}
	if cfg.DNS.Port == 0 {
		cfg.DNS.Port = DefaultDNSPort
	}
	if len(cfg.DNS.Upstreams) == 0 {
		cfg.DNS.Upstreams = []string{"223.5.5.5", "119.29.29.29"}
	}
	if cfg.Runtime.RedirPort == 0 {
		cfg.Runtime.RedirPort = 17892
	}
	if cfg.Runtime.UDPRedirPort == 0 {
		cfg.Runtime.UDPRedirPort = 17893
	}
	if cfg.Runtime.APIPort == 0 {
		cfg.Runtime.APIPort = 19090
	}
	if cfg.Runtime.LogLevel == "" {
		cfg.Runtime.LogLevel = "info"
	}
	if cfg.Runtime.FakeIPRange == "" {
		cfg.Runtime.FakeIPRange = "198.18.0.0/16"
	}
	// Proxy mode requires fake-ip + QUIC block: without them devices resolve
	// via mainland upstreams (polluted answers) and the egress proxy receives
	// bare IPs that domain rules can never match. v4.0.0 shipped fake_ip:false
	// as the default, so persisted configs are healed here on every load/save.
	if cfg.Egress.Mode == EgressProxy {
		cfg.DNS.FakeIP = true
		cfg.QUICBlock = true
	}
	cfg.IPv6Policy = strings.ToLower(strings.TrimSpace(cfg.IPv6Policy))
	cfg.ProxyFailure.Action = strings.ToLower(strings.TrimSpace(cfg.ProxyFailure.Action))
	if cfg.ProxyFailure.Action == "" {
		cfg.ProxyFailure.Action = ProxyFailDirect
	}
	for i := range cfg.Egress.Upstreams {
		u := &cfg.Egress.Upstreams[i]
		u.Name = strings.ToLower(strings.TrimSpace(u.Name))
		u.Type = strings.ToLower(strings.TrimSpace(u.Type))
		if u.Type == "https" {
			u.Type = ProxyTypeHTTP
			u.TLS = true
		}
		if u.Type == "" {
			u.Type = ProxyTypeHTTP
		}
		u.Host = strings.TrimSpace(u.Host)
		u.Via = strings.ToLower(strings.TrimSpace(u.Via))
		if u.Via == "" {
			u.Via = UpstreamViaDirect
		}
	}
	for i := range cfg.Egress.UpstreamGroups {
		g := &cfg.Egress.UpstreamGroups[i]
		g.Name = strings.ToLower(strings.TrimSpace(g.Name))
		if g.Enabled == nil {
			g.Enabled = BoolPtr(true)
		}
		g.Active = strings.ToLower(strings.TrimSpace(g.Active))
		seen := make(map[string]struct{}, len(g.Members))
		dedup := make([]string, 0, len(g.Members))
		for _, m := range g.Members {
			m = strings.ToLower(strings.TrimSpace(m))
			if m == "" {
				continue
			}
			if _, ok := seen[m]; ok {
				continue
			}
			seen[m] = struct{}{}
			dedup = append(dedup, m)
		}
		g.Members = dedup
		if len(g.Members) == 0 {
			g.Active = ""
		} else if g.Active == "" {
			g.Active = g.Members[0]
		}
	}
	for i := range cfg.Routing.Rules {
		cfg.Routing.Rules[i].Type = strings.ToLower(strings.TrimSpace(cfg.Routing.Rules[i].Type))
		cfg.Routing.Rules[i].Value = strings.ToLower(strings.Trim(strings.TrimSpace(cfg.Routing.Rules[i].Value), "."))
		cfg.Routing.Rules[i].Action = strings.ToLower(strings.TrimSpace(cfg.Routing.Rules[i].Action))
		cfg.Routing.Rules[i].Group = strings.TrimSpace(cfg.Routing.Rules[i].Group)
	}
}

// Validate checks the config is internally consistent.
func Validate(cfg *Config) error {
	if cfg.Gateway.AccessMode != "" && cfg.Gateway.AccessMode != "hotspot" {
		return errors.New("gateway.access_mode 必须为空或 hotspot")
	}
	if cfg.Gateway.AccessMode == "hotspot" && (!cfg.DNS.Enabled || cfg.DNS.Port == 53) {
		return errors.New("热点接入需要开启内置 DNS，且使用非 53 端口以兼容系统互联网共享")
	}

	p := cfg.HTTPProxy
	for _, value := range p.AuthBypassIPs {
		ip, err := netip.ParseAddr(value)
		if err != nil || ip.Zone() != "" || !(ip.Unmap().IsPrivate() || ip.IsLoopback() || ip.IsLinkLocalUnicast()) {
			return fmt.Errorf("http_proxy.auth_bypass_ips 必须是独立的局域网或回环 IP 地址，不能使用网段或主机名: %q", value)
		}
	}
	if p.Port < 1 || p.Port > 65535 {
		return errors.New("http_proxy.port 必须在 1–65535 之间")
	}
	if p.Auth != "none" && p.Auth != "basic" {
		return errors.New("http_proxy.auth 必须是 none/basic")
	}
	if p.Auth == "basic" && (p.Username == "" || p.Password == "" || strings.ContainsAny(p.Username, ":\r\n") || strings.ContainsAny(p.Password, "\r\n")) {
		return errors.New("HTTP 代理认证需要用户名和密码，用户名不能包含冒号或换行")
	}
	if p.Enabled && (p.Port == cfg.Runtime.RedirPort || p.Port == cfg.Runtime.APIPort || (cfg.DNS.Enabled && p.Port == cfg.DNS.Port)) {
		return errors.New("HTTP 代理端口不能与 DNS、透明转发或状态 API 端口相同")
	}

	switch cfg.IPv6Policy {
	case IPv6PolicyNone, IPv6PolicyBlock:
	default:
		return fmt.Errorf("ipv6_policy 必须是 空/block，当前: %q", cfg.IPv6Policy)
	}
	switch cfg.ProxyFailure.Action {
	case ProxyFailDirect, ProxyFailReject, ProxyFailKeepProxy:
	default:
		return fmt.Errorf("proxy_failure.action 必须是 direct/reject/keep-proxy，当前: %q", cfg.ProxyFailure.Action)
	}
	switch cfg.Egress.Mode {
	case EgressDirect, EgressProxy:
	default:
		return fmt.Errorf("egress.mode 必须是 direct/proxy，当前: %q", cfg.Egress.Mode)
	}
	if cfg.Egress.Mode == EgressProxy {
		p := cfg.Egress.Proxy
		switch p.Type {
		case ProxyTypeHTTP, ProxyTypeSOCKS5:
		default:
			return fmt.Errorf("egress.proxy.type 必须是 http/socks5，当前: %q", p.Type)
		}
		if p.Host == "" {
			return errors.New("egress.proxy.host 不能为空")
		}
		if p.Port <= 0 || p.Port > 65535 {
			return fmt.Errorf("egress.proxy.port 不合法: %d", p.Port)
		}
	}
	upstreamNames := make(map[string]struct{}, len(cfg.Egress.Upstreams))
	for i, u := range cfg.Egress.Upstreams {
		if !IsValidUpstreamName(u.Name) {
			return fmt.Errorf("egress.upstreams[%d].name 不合法: %q（仅允许小写字母、数字、-、_，且不能使用保留名）", i, u.Name)
		}
		if _, dup := upstreamNames[u.Name]; dup {
			return fmt.Errorf("egress.upstreams 存在重复节点名: %q", u.Name)
		}
		upstreamNames[u.Name] = struct{}{}
		switch u.Type {
		case ProxyTypeHTTP, ProxyTypeSOCKS5:
		default:
			return fmt.Errorf("egress.upstreams[%s].type 必须是 http/socks5，当前: %q", u.Name, u.Type)
		}
		if u.Host == "" || strings.ContainsAny(u.Host, " \t\r\n/") {
			return fmt.Errorf("egress.upstreams[%s].host 不合法: %q", u.Name, u.Host)
		}
		if u.Port <= 0 || u.Port > 65535 {
			return fmt.Errorf("egress.upstreams[%s].port 不合法: %d", u.Name, u.Port)
		}
		switch u.Via {
		case UpstreamViaDirect, UpstreamViaProxy:
		default:
			return fmt.Errorf("egress.upstreams[%s].via 必须是 direct/proxy，当前: %q", u.Name, u.Via)
		}
	}
	groupNames := make(map[string]struct{}, len(cfg.Egress.UpstreamGroups))
	for i, g := range cfg.Egress.UpstreamGroups {
		if !IsValidUpstreamName(g.Name) {
			return fmt.Errorf("egress.upstream_groups[%d].name 不合法: %q（仅允许小写字母、数字、-、_，且不能使用保留名）", i, g.Name)
		}
		if _, dup := groupNames[g.Name]; dup {
			return fmt.Errorf("egress.upstream_groups 存在重复分组名: %q", g.Name)
		}
		if _, clash := upstreamNames[g.Name]; clash {
			return fmt.Errorf("egress.upstream_groups[%s] 与扩展节点同名，请使用不同代号", g.Name)
		}
		groupNames[g.Name] = struct{}{}
		memberSet := make(map[string]struct{}, len(g.Members))
		for _, m := range g.Members {
			if _, exists := upstreamNames[m]; !exists {
				return fmt.Errorf("egress.upstream_groups[%s] 引用了不存在的扩展节点: %q", g.Name, m)
			}
			memberSet[m] = struct{}{}
		}
		if g.Active != "" {
			if _, ok := memberSet[g.Active]; !ok {
				return fmt.Errorf("egress.upstream_groups[%s].active 必须是组内成员: %q", g.Name, g.Active)
			}
		}
	}
	for _, port := range []struct {
		name string
		v    int
	}{
		{"dns.port", cfg.DNS.Port},
		{"runtime.redir_port", cfg.Runtime.RedirPort},
		{"runtime.api_port", cfg.Runtime.APIPort},
	} {
		if port.v <= 0 || port.v > 65535 {
			return fmt.Errorf("%s 不合法: %d", port.name, port.v)
		}
	}
	for _, u := range cfg.DNS.Upstreams {
		u = strings.TrimSpace(u)
		if u == "" {
			continue
		}
		host := u
		if ap, err := netip.ParseAddrPort(u); err == nil {
			host = ap.Addr().String()
		}
		if _, err := netip.ParseAddr(host); err != nil {
			// allow hostnames too, but not garbage
			if strings.ContainsAny(host, " \t/") {
				return fmt.Errorf("dns.upstreams 包含非法条目: %q", u)
			}
		}
	}
	if _, err := netip.ParsePrefix(cfg.Runtime.FakeIPRange); err != nil {
		return fmt.Errorf("runtime.fake_ip_range 不合法: %q", cfg.Runtime.FakeIPRange)
	}
	for i, rule := range cfg.Routing.Rules {
		switch rule.Type {
		case RuleDomain, RuleDomainSuffix:
			if rule.Value == "" || strings.ContainsAny(rule.Value, " /\t") {
				return fmt.Errorf("routing.rules[%d].value 不合法", i)
			}
		case RuleIPCIDR:
			if _, err := netip.ParsePrefix(rule.Value); err != nil {
				return fmt.Errorf("routing.rules[%d].value 不是合法 CIDR: %q", i, rule.Value)
			}
		case RuleSrcIP:
			if _, err := netip.ParseAddr(rule.Value); err != nil {
				return fmt.Errorf("routing.rules[%d].value 不是合法 IP: %q", i, rule.Value)
			}
		default:
			return fmt.Errorf("routing.rules[%d].type 必须是 domain/domain-suffix/ip-cidr/src-ip", i)
		}
		switch rule.Action {
		case EgressProxy, EgressDirect, RouteReject:
		default:
			if name, ok := ParseProxyAction(rule.Action); ok {
				if _, exists := upstreamNames[name]; exists {
					continue
				}
				if _, exists := groupNames[name]; exists {
					continue
				}
				return fmt.Errorf("routing.rules[%d].action 引用了不存在的扩展节点或节点组: %q", i, name)
			}
			return fmt.Errorf("routing.rules[%d].action 必须是 proxy/direct/reject 或 proxy:<节点或组名>", i)
		}
	}
	return nil
}

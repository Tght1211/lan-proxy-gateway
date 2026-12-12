package app

import (
	"context"
	"errors"
	"fmt"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/tght/lan-proxy-gateway/internal/config"
	"github.com/tght/lan-proxy-gateway/internal/systemproxy"
)

var (
	effectiveSystemProxy    = systemproxy.Effective
	enableLocalHTTPProxy    = systemproxy.EnableLocalHTTP
	disableMatchingProxy    = systemproxy.DisableMatching
	localProxyGuardInterval = 15 * time.Second
	localProxyConflictWin   = 2 * time.Minute
)

const localProxyRepeatedThreshold = 3

// LocalSystemProxyStatus describes whether the host OS system proxy is
// currently routed to this gateway's own HTTP proxy listener (127.0.0.1:<port>),
// along with persisted user/default intent and periodic guard telemetry.
type LocalSystemProxyStatus struct {
	Supported         bool       `json:"supported"`
	Enabled           bool       `json:"enabled"`
	Desired           bool       `json:"desired"`
	Guard             bool       `json:"guard"`
	Port              int        `json:"port,omitempty"`
	Current           string     `json:"current,omitempty"`
	Conflict          bool       `json:"conflict,omitempty"`
	ReappliedCount    int        `json:"reapplied_count,omitempty"`
	LastOverwrittenBy string     `json:"last_overwritten_by,omitempty"`
	LastReappliedAt   *time.Time `json:"last_reapplied_at,omitempty"`
	RepeatedConflict  bool       `json:"repeated_conflict,omitempty"`
}

// LocalSystemProxyUpdate patches the local system proxy toggle and/or guard setting.
type LocalSystemProxyUpdate struct {
	Enabled *bool `json:"enabled,omitempty"`
	Guard   *bool `json:"guard,omitempty"`
}

type localProxyGuardState struct {
	mu                sync.Mutex
	reappliedCount    int
	lastOverwrittenBy string
	lastReappliedAt   *time.Time
	recentOverwrites  []time.Time
	repeatedConflict  bool
}

func (g *localProxyGuardState) recordOverwrite(now time.Time, previous string, reapplied bool) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if previous != "" {
		g.lastOverwrittenBy = previous
	}
	if reapplied {
		g.reappliedCount++
		ts := now
		g.lastReappliedAt = &ts
		g.recentOverwrites = pruneTimes(append(g.recentOverwrites, now), now.Add(-localProxyConflictWin))
		g.repeatedConflict = len(g.recentOverwrites) >= localProxyRepeatedThreshold
	}
}

func (g *localProxyGuardState) prune(now time.Time) {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.recentOverwrites = pruneTimes(g.recentOverwrites, now.Add(-localProxyConflictWin))
	g.repeatedConflict = len(g.recentOverwrites) >= localProxyRepeatedThreshold
}

func (g *localProxyGuardState) resetConflict() {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.recentOverwrites = nil
	g.repeatedConflict = false
	g.lastOverwrittenBy = ""
}

func (g *localProxyGuardState) snapshot(st *LocalSystemProxyStatus) {
	g.mu.Lock()
	defer g.mu.Unlock()
	now := time.Now()
	g.recentOverwrites = pruneTimes(g.recentOverwrites, now.Add(-localProxyConflictWin))
	g.repeatedConflict = len(g.recentOverwrites) >= localProxyRepeatedThreshold
	st.ReappliedCount = g.reappliedCount
	st.LastOverwrittenBy = g.lastOverwrittenBy
	st.LastReappliedAt = g.lastReappliedAt
	st.RepeatedConflict = g.repeatedConflict
}

func pruneTimes(items []time.Time, cutoff time.Time) []time.Time {
	out := items[:0]
	for _, ts := range items {
		if !ts.Before(cutoff) {
			out = append(out, ts)
		}
	}
	return out
}

func (a *App) LocalSystemProxyStatus() LocalSystemProxyStatus {
	return a.localSystemProxyStatus(nil)
}

func (a *App) localSystemProxyStatus(guard *localProxyGuardState) LocalSystemProxyStatus {
	cfg := a.getCfg()
	port := cfg.HTTPProxy.Port
	desired := cfg.HTTPProxy.LocalSystemProxyEnabled()
	guardOn := cfg.HTTPProxy.SystemProxyGuardEnabled()

	eff, err := effectiveSystemProxy()
	if errors.Is(err, systemproxy.ErrNotSupported) {
		return LocalSystemProxyStatus{
			Supported: false,
			Desired:   desired,
			Guard:     guardOn,
			Port:      port,
		}
	}
	st := LocalSystemProxyStatus{
		Supported: true,
		Desired:   desired,
		Guard:     guardOn,
		Port:      port,
	}
	if err == nil {
		if eff.MatchesLocalHTTP(port) {
			st.Enabled = true
			st.Current = eff.ActiveSummary()
		} else if eff.AnyEnabled() {
			st.Enabled = false
			st.Conflict = true
			st.Current = eff.ActiveSummary()
		}
	}
	if guard != nil {
		guard.snapshot(&st)
	}
	return st
}

// CleanupLocalSystemProxy turns off the host system proxy ONLY if it currently
// points to this gateway's local HTTP proxy port, preventing host blackholing
// when the daemon stops without touching external proxies such as Clash Verge.
func (a *App) CleanupLocalSystemProxy() {
	port := a.getCfg().HTTPProxy.Port
	if port <= 0 {
		return
	}
	_, _ = disableMatchingProxy("127.0.0.1", port)
}

// SetLocalSystemProxy toggles the host OS system proxy to point at this
// gateway's own HTTP proxy listener. When the daemon is running, the request
// is executed via the loopback API inside the root daemon (no sudo prompt).
func (a *App) SetLocalSystemProxy(ctx context.Context, enable bool) (LocalSystemProxyStatus, error) {
	return a.UpdateLocalSystemProxy(ctx, LocalSystemProxyUpdate{Enabled: &enable})
}

// UpdateLocalSystemProxy updates the local system proxy toggle and/or guard setting.
func (a *App) UpdateLocalSystemProxy(ctx context.Context, update LocalSystemProxyUpdate) (LocalSystemProxyStatus, error) {
	if a.Running() {
		return apiClient(a.getCfg().Runtime.APIPort, a.Paths.ConfigFile).UpdateLocalSystemProxy(ctx, update)
	}
	if update.Enabled != nil && *update.Enabled {
		return a.LocalSystemProxyStatus(), errors.New("网关核心未运行，请先启动核心后再开启本机系统代理")
	}
	cfg := *a.getCfg()
	changed := false
	if update.Enabled != nil {
		cfg.HTTPProxy.LocalSystemProxy = config.BoolPtr(*update.Enabled)
		changed = true
	}
	if update.Guard != nil {
		cfg.HTTPProxy.SystemProxyGuard = config.BoolPtr(*update.Guard)
		changed = true
	}
	if changed {
		config.Normalize(&cfg)
		if err := config.Save(&cfg, a.Paths.ConfigFile); err != nil {
			return a.LocalSystemProxyStatus(), err
		}
		a.setCfg(&cfg)
	}
	if update.Enabled != nil && !*update.Enabled {
		if _, err := disableMatchingProxy("127.0.0.1", cfg.HTTPProxy.Port); err != nil && !errors.Is(err, systemproxy.ErrNotSupported) {
			return a.LocalSystemProxyStatus(), err
		}
	}
	return a.LocalSystemProxyStatus(), nil
}

// initLocalSystemProxy applies the persisted/default local system proxy on daemon startup.
func (rt *daemonRuntime) initLocalSystemProxy(a *App) {
	cfg := a.getCfg()
	if !cfg.HTTPProxy.LocalSystemProxyEnabled() {
		return
	}
	if _, err := effectiveSystemProxy(); errors.Is(err, systemproxy.ErrNotSupported) {
		return
	}
	if _, err := rt.setLocalSystemProxy(a, true); err != nil && rt.logger != nil {
		rt.logger.Warn("启动时自动开启本机系统代理失败", "err", err)
	}
}

// startLocalProxyGuard periodically checks whether macOS system proxy still
// points at this gateway's HTTP proxy port and restores it if another app
// overwrote it while guard is enabled.
func (rt *daemonRuntime) startLocalProxyGuard(ctx context.Context, a *App) {
	if _, err := effectiveSystemProxy(); errors.Is(err, systemproxy.ErrNotSupported) {
		return
	}
	interval := localProxyGuardInterval
	if interval <= 0 {
		interval = 15 * time.Second
	}
	ticker := time.NewTicker(interval)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			if !rt.checkLocalProxyGuardOnce(a) {
				return
			}
		}
	}
}

func (rt *daemonRuntime) checkLocalProxyGuardOnce(a *App) bool {
	cfg := a.getCfg()
	if !cfg.HTTPProxy.LocalSystemProxyEnabled() || !cfg.HTTPProxy.Enabled {
		rt.localProxyGuard.resetConflict()
		return true
	}
	rt.httpMu.Lock()
	listenerReady := rt.httpProxy != nil && rt.httpProxyPort == cfg.HTTPProxy.Port
	rt.httpMu.Unlock()
	if !listenerReady {
		return true
	}
	if isSelfLoopEgress(cfg) {
		return true
	}

	eff, err := effectiveSystemProxy()
	if errors.Is(err, systemproxy.ErrNotSupported) {
		return false
	}
	if err != nil {
		return true
	}
	now := time.Now()
	if eff.MatchesLocalHTTP(cfg.HTTPProxy.Port) {
		rt.localProxyGuard.prune(now)
		return true
	}

	previous := eff.ActiveSummary()
	if previous == "" {
		previous = "已关闭"
	}
	if cfg.HTTPProxy.SystemProxyGuardEnabled() {
		if err := enableLocalHTTPProxy("127.0.0.1", cfg.HTTPProxy.Port); err != nil {
			if rt.logger != nil {
				rt.logger.Warn("系统代理守卫自动恢复失败", "previous", previous, "port", cfg.HTTPProxy.Port, "err", err)
			}
			return true
		}
		rt.localProxyGuard.recordOverwrite(now, previous, true)
		if rt.logger != nil {
			rt.logger.Warn("系统代理守卫检测到外部变更，已自动恢复本机系统代理",
				"previous", previous,
				"port", cfg.HTTPProxy.Port)
		}
	} else {
		rt.localProxyGuard.recordOverwrite(now, previous, false)
	}
	return true
}

func (rt *daemonRuntime) updateLocalSystemProxy(a *App, update LocalSystemProxyUpdate) (LocalSystemProxyStatus, error) {
	if _, err := effectiveSystemProxy(); errors.Is(err, systemproxy.ErrNotSupported) {
		return a.localSystemProxyStatus(&rt.localProxyGuard), systemproxy.ErrNotSupported
	}
	if update.Guard != nil {
		cfg := *a.getCfg()
		cfg.HTTPProxy.SystemProxyGuard = config.BoolPtr(*update.Guard)
		config.Normalize(&cfg)
		if err := config.Save(&cfg, a.Paths.ConfigFile); err != nil {
			return a.localSystemProxyStatus(&rt.localProxyGuard), err
		}
		a.setCfg(&cfg)
		if *update.Guard && update.Enabled == nil && cfg.HTTPProxy.LocalSystemProxyEnabled() {
			rt.checkLocalProxyGuardOnce(a)
		}
	}
	if update.Enabled != nil {
		return rt.setLocalSystemProxy(a, *update.Enabled)
	}
	return a.localSystemProxyStatus(&rt.localProxyGuard), nil
}

func (rt *daemonRuntime) setLocalSystemProxy(a *App, enable bool) (LocalSystemProxyStatus, error) {
	if _, err := effectiveSystemProxy(); errors.Is(err, systemproxy.ErrNotSupported) {
		return a.localSystemProxyStatus(&rt.localProxyGuard), systemproxy.ErrNotSupported
	}
	if !enable {
		cfg := *a.getCfg()
		port := cfg.HTTPProxy.Port
		cfg.HTTPProxy.LocalSystemProxy = config.BoolPtr(false)
		config.Normalize(&cfg)
		if err := config.Save(&cfg, a.Paths.ConfigFile); err != nil {
			return a.localSystemProxyStatus(&rt.localProxyGuard), err
		}
		a.setCfg(&cfg)
		rt.localProxyGuard.resetConflict()
		if _, err := disableMatchingProxy("127.0.0.1", port); err != nil {
			return a.localSystemProxyStatus(&rt.localProxyGuard), err
		}
		if rt.logger != nil {
			rt.logger.Info("已关闭本机系统代理", "port", port)
		}
		return a.localSystemProxyStatus(&rt.localProxyGuard), nil
	}

	cfg := *a.getCfg()
	if isSelfLoopEgress(&cfg) {
		return a.localSystemProxyStatus(&rt.localProxyGuard), fmt.Errorf("上游出口端口 (%d) 与 HTTP 代理端口相同，开启本机系统代理会造成回环", cfg.HTTPProxy.Port)
	}

	needSave := false
	if !cfg.HTTPProxy.Enabled {
		cfg.HTTPProxy.Enabled = true
		needSave = true
	}
	if cfg.HTTPProxy.LocalSystemProxy == nil || !*cfg.HTTPProxy.LocalSystemProxy {
		cfg.HTTPProxy.LocalSystemProxy = config.BoolPtr(true)
		needSave = true
	}
	if cfg.HTTPProxy.Auth == "basic" && !slices.Contains(cfg.HTTPProxy.AuthBypassIPs, "127.0.0.1") {
		cfg.HTTPProxy.AuthBypassIPs = append(append([]string(nil), cfg.HTTPProxy.AuthBypassIPs...), "127.0.0.1")
		needSave = true
	}
	if needSave {
		config.Normalize(&cfg)
		if err := config.Validate(&cfg); err != nil {
			return a.localSystemProxyStatus(&rt.localProxyGuard), err
		}
		if err := rt.syncHTTPProxy(&cfg); err != nil {
			return a.localSystemProxyStatus(&rt.localProxyGuard), err
		}
		if err := config.Save(&cfg, a.Paths.ConfigFile); err != nil {
			return a.localSystemProxyStatus(&rt.localProxyGuard), err
		}
		a.setCfg(&cfg)
	} else if rt.httpProxy == nil {
		if err := rt.syncHTTPProxy(&cfg); err != nil {
			return a.localSystemProxyStatus(&rt.localProxyGuard), err
		}
	}

	if err := enableLocalHTTPProxy("127.0.0.1", cfg.HTTPProxy.Port); err != nil {
		return a.localSystemProxyStatus(&rt.localProxyGuard), err
	}
	rt.localProxyGuard.resetConflict()
	if rt.logger != nil {
		rt.logger.Info("已开启本机系统代理", "port", cfg.HTTPProxy.Port)
	}
	return a.localSystemProxyStatus(&rt.localProxyGuard), nil
}

func isSelfLoopEgress(cfg *config.Config) bool {
	return cfg.Egress.Mode == config.EgressProxy &&
		isLoopbackHostString(cfg.Egress.Proxy.Host) &&
		cfg.Egress.Proxy.Port == cfg.HTTPProxy.Port
}

func isLoopbackHostString(host string) bool {
	switch strings.ToLower(strings.TrimSpace(host)) {
	case "127.0.0.1", "localhost", "::1":
		return true
	default:
		return false
	}
}

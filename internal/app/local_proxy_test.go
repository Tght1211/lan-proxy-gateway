package app

import (
	"path/filepath"
	"slices"
	"testing"

	"github.com/tght/lan-proxy-gateway/internal/config"
	"github.com/tght/lan-proxy-gateway/internal/systemproxy"
)

func stubSystemProxy(t *testing.T) *systemproxy.EffectiveStatus {
	t.Helper()
	origEff := effectiveSystemProxy
	origEnable := enableLocalHTTPProxy
	origDisable := disableMatchingProxy
	t.Cleanup(func() {
		effectiveSystemProxy = origEff
		enableLocalHTTPProxy = origEnable
		disableMatchingProxy = origDisable
	})
	state := &systemproxy.EffectiveStatus{}
	effectiveSystemProxy = func() (systemproxy.EffectiveStatus, error) {
		return *state, nil
	}
	enableLocalHTTPProxy = func(host string, port int) error {
		state.HTTPEnabled = true
		state.HTTPHost = host
		state.HTTPPort = port
		state.HTTPSEnabled = true
		state.HTTPSHost = host
		state.HTTPSPort = port
		state.SOCKSEnabled = false
		return nil
	}
	disableMatchingProxy = func(host string, port int) (bool, error) {
		if state.MatchesLocalHTTP(port) {
			state.HTTPEnabled = false
			state.HTTPSEnabled = false
			return true, nil
		}
		return false, nil
	}
	return state
}

func newLocalProxyTestApp(t *testing.T, cfg *config.Config) *App {
	t.Helper()
	dir := t.TempDir()
	cfgFile := filepath.Join(dir, "gateway.yaml")
	config.Normalize(cfg)
	if err := config.Save(cfg, cfgFile); err != nil {
		t.Fatalf("save config: %v", err)
	}
	return &App{
		Cfg:   cfg,
		Paths: config.Paths{ConfigFile: cfgFile},
	}
}

func TestLocalSystemProxyStatusStates(t *testing.T) {
	state := stubSystemProxy(t)
	cfg := config.Default()
	cfg.HTTPProxy.Port = 17890
	a := newLocalProxyTestApp(t, cfg)

	// Off
	st := a.LocalSystemProxyStatus()
	if !st.Supported || st.Enabled || st.Conflict {
		t.Fatalf("expected off state, got %+v", st)
	}

	// External proxy conflict (e.g. Clash Verge on 7897)
	state.HTTPEnabled = true
	state.HTTPHost = "127.0.0.1"
	state.HTTPPort = 7897
	st = a.LocalSystemProxyStatus()
	if st.Enabled || !st.Conflict || st.Current != "http 127.0.0.1:7897" {
		t.Fatalf("expected conflict state, got %+v", st)
	}

	// Active on gateway port
	state.HTTPPort = 17890
	st = a.LocalSystemProxyStatus()
	if !st.Enabled || st.Conflict || st.Current != "http 127.0.0.1:17890" {
		t.Fatalf("expected enabled state, got %+v", st)
	}
}

func TestSetLocalSystemProxyAutoPreparesAndCleansUp(t *testing.T) {
	state := stubSystemProxy(t)
	cfg := config.Default()
	cfg.HTTPProxy.Enabled = false
	cfg.HTTPProxy.Port = 0 // pick an ephemeral port below
	cfg.HTTPProxy.Port = 18890
	cfg.HTTPProxy.Auth = "basic"
	cfg.HTTPProxy.Username = "u"
	cfg.HTTPProxy.Password = "p"
	cfg.Egress.Mode = config.EgressProxy
	cfg.Egress.Proxy = config.ProxyConfig{Type: config.ProxyTypeHTTP, Host: "127.0.0.1", Port: 7897}
	a := newLocalProxyTestApp(t, cfg)
	rt := &daemonRuntime{eventCh: make(chan serviceEvent, 1)}
	t.Cleanup(func() {
		if rt.httpProxy != nil {
			_ = rt.httpProxy.Close()
		}
	})

	// Enabling should auto-enable http_proxy, add 127.0.0.1 bypass, and set OS proxy.
	st, err := rt.setLocalSystemProxy(a, true)
	if err != nil {
		t.Fatalf("enable failed: %v", err)
	}
	if !st.Enabled || !state.MatchesLocalHTTP(18890) {
		t.Fatalf("expected enabled on 18890, status=%+v state=%+v", st, state)
	}
	if !a.getCfg().HTTPProxy.Enabled {
		t.Fatalf("expected http_proxy to be auto-enabled")
	}
	if !slices.Contains(a.getCfg().HTTPProxy.AuthBypassIPs, "127.0.0.1") {
		t.Fatalf("expected 127.0.0.1 added to auth_bypass_ips, got %v", a.getCfg().HTTPProxy.AuthBypassIPs)
	}

	// Disabling http_proxy should automatically clean up OS proxy.
	disabledCfg := *a.getCfg()
	disabledCfg.HTTPProxy.Enabled = false
	if err := rt.syncHTTPProxy(&disabledCfg); err != nil {
		t.Fatalf("syncHTTPProxy disable: %v", err)
	}
	if state.HTTPEnabled {
		t.Fatalf("expected OS proxy cleaned up when http_proxy disabled")
	}
}

func TestSetLocalSystemProxyRejectsSelfLoop(t *testing.T) {
	stubSystemProxy(t)
	cfg := config.Default()
	cfg.HTTPProxy.Enabled = true
	cfg.HTTPProxy.Port = 18891
	cfg.Egress.Mode = config.EgressProxy
	cfg.Egress.Proxy = config.ProxyConfig{Type: config.ProxyTypeHTTP, Host: "127.0.0.1", Port: 18891}
	a := newLocalProxyTestApp(t, cfg)
	rt := &daemonRuntime{eventCh: make(chan serviceEvent, 1)}

	if _, err := rt.setLocalSystemProxy(a, true); err == nil {
		t.Fatalf("expected self-loop error")
	}
}

func TestCleanupPreservesExternalProxy(t *testing.T) {
	state := stubSystemProxy(t)
	state.HTTPEnabled = true
	state.HTTPHost = "127.0.0.1"
	state.HTTPPort = 7897

	cfg := config.Default()
	cfg.HTTPProxy.Port = 17890
	a := newLocalProxyTestApp(t, cfg)

	a.CleanupLocalSystemProxy()
	if !state.HTTPEnabled || state.HTTPPort != 7897 {
		t.Fatalf("CleanupLocalSystemProxy must not clobber external proxy, got %+v", state)
	}
}

func TestLocalProxyGuardReappliesAndDetectsRepeatedConflict(t *testing.T) {
	state := stubSystemProxy(t)
	cfg := config.Default()
	cfg.HTTPProxy.Enabled = true
	cfg.HTTPProxy.Port = 18892
	cfg.HTTPProxy.LocalSystemProxy = nil // nil defaults to enabled when http_proxy.enabled is true
	cfg.HTTPProxy.SystemProxyGuard = nil // nil defaults to guard enabled
	a := newLocalProxyTestApp(t, cfg)
	rt := &daemonRuntime{eventCh: make(chan serviceEvent, 1)}
	t.Cleanup(func() {
		if rt.httpProxy != nil {
			_ = rt.httpProxy.Close()
		}
	})

	// Startup init auto-enables OS system proxy.
	rt.initLocalSystemProxy(a)
	if !state.MatchesLocalHTTP(18892) {
		t.Fatalf("expected startup init to enable system proxy on 18892, got %+v", state)
	}

	// Simulate another app (e.g. Clash Verge) hijacking system proxy 3 times.
	for i := 1; i <= 3; i++ {
		state.HTTPEnabled = true
		state.HTTPHost = "127.0.0.1"
		state.HTTPPort = 7897
		rt.checkLocalProxyGuardOnce(a)
		if !state.MatchesLocalHTTP(18892) {
			t.Fatalf("iteration %d: expected guard to restore 18892, got %+v", i, state)
		}
	}

	st := a.localSystemProxyStatus(&rt.localProxyGuard)
	if st.ReappliedCount != 3 || !st.RepeatedConflict || st.LastOverwrittenBy != "http 127.0.0.1:7897" {
		t.Fatalf("unexpected guard status after 3 overwrites: %+v", st)
	}

	// Disabling guard stops auto-overwrite while still reporting conflict.
	guardOff := false
	if _, err := rt.updateLocalSystemProxy(a, LocalSystemProxyUpdate{Guard: &guardOff}); err != nil {
		t.Fatalf("disable guard: %v", err)
	}
	state.HTTPPort = 7897
	rt.checkLocalProxyGuardOnce(a)
	if state.HTTPPort != 7897 {
		t.Fatalf("expected guard-off not to overwrite external proxy, got %+v", state)
	}
	st = a.localSystemProxyStatus(&rt.localProxyGuard)
	if st.Enabled || !st.Conflict || !st.Desired || st.Guard {
		t.Fatalf("expected conflict status with guard off, got %+v", st)
	}

	// Explicitly turning local system proxy off persists local_system_proxy: false.
	if _, err := rt.setLocalSystemProxy(a, false); err != nil {
		t.Fatalf("disable local proxy: %v", err)
	}
	if a.getCfg().HTTPProxy.LocalSystemProxyEnabled() {
		t.Fatalf("expected LocalSystemProxyEnabled false after explicit disable")
	}
}

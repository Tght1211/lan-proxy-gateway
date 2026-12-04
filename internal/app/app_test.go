package app

import (
	"context"
	"errors"
	"testing"

	"github.com/tght/lan-proxy-gateway/internal/config"
	"github.com/tght/lan-proxy-gateway/internal/platform"
)

type fakePlatform struct {
	loopback      bool
	restoreCalled int
	restoreErr    error
}

func (p *fakePlatform) DetectNetwork() (platform.NetworkInfo, error) {
	return platform.NetworkInfo{}, nil
}
func (p *fakePlatform) EnableIPForward() error          { return nil }
func (p *fakePlatform) DisableIPForward() error         { return nil }
func (p *fakePlatform) IPForwardEnabled() (bool, error) { return false, nil }
func (p *fakePlatform) IsAdmin() (bool, error)          { return true, nil }
func (p *fakePlatform) InstallService(string) error     { return nil }
func (p *fakePlatform) UninstallService() error         { return nil }
func (p *fakePlatform) ServiceStatus() (string, error)  { return "", nil }
func (p *fakePlatform) SetLocalDNSToLoopback() error    { return nil }
func (p *fakePlatform) RestoreLocalDNS() error {
	p.restoreCalled++
	return p.restoreErr
}
func (p *fakePlatform) LocalDNSIsLoopback() (bool, error) { return p.loopback, nil }

func TestStopRestoresLocalDNSWhenLoopback(t *testing.T) {
	plat := &fakePlatform{loopback: true}
	a := &App{Plat: plat, Cfg: config.Default()}

	if err := a.Stop(); err != nil {
		t.Fatalf("Stop: %v", err)
	}
	if plat.restoreCalled != 1 {
		t.Fatalf("RestoreLocalDNS calls = %d, want 1", plat.restoreCalled)
	}
}

func TestStopSkipsLocalDNSRestoreWhenNotLoopback(t *testing.T) {
	plat := &fakePlatform{loopback: false}
	a := &App{Plat: plat, Cfg: config.Default()}

	if err := a.Stop(); err != nil {
		t.Fatalf("Stop: %v", err)
	}
	if plat.restoreCalled != 0 {
		t.Fatalf("RestoreLocalDNS calls = %d, want 0", plat.restoreCalled)
	}
}

func TestStopReportsLocalDNSRestoreFailure(t *testing.T) {
	restoreErr := errors.New("boom")
	plat := &fakePlatform{loopback: true, restoreErr: restoreErr}
	a := &App{Plat: plat, Cfg: config.Default()}

	if err := a.Stop(); !errors.Is(err, restoreErr) {
		t.Fatalf("Stop error = %v, want restore error", err)
	}
}

// ---------- buildDialer / firewallConfig / dnsOptions ----------

func TestBuildDialerKinds(t *testing.T) {
	d, err := buildDialer(config.EgressConfig{Mode: config.EgressDirect})
	if err != nil || d == nil {
		t.Fatalf("direct dialer: %v", err)
	}
	for _, typ := range []string{config.ProxyTypeSOCKS5, config.ProxyTypeHTTP} {
		d, err := buildDialer(config.EgressConfig{
			Mode:  config.EgressProxy,
			Proxy: config.ProxyConfig{Type: typ, Host: "127.0.0.1", Port: 7897},
		})
		if err != nil || d == nil {
			t.Fatalf("%s dialer: %v", typ, err)
		}
	}
	if _, err := buildDialer(config.EgressConfig{
		Mode:  config.EgressProxy,
		Proxy: config.ProxyConfig{Type: "vless", Host: "h", Port: 1},
	}); err == nil {
		t.Fatal("want error for unsupported proxy type")
	}
}

func TestFirewallConfigModes(t *testing.T) {
	cfg := config.Default()
	cfg.Egress.Mode = config.EgressDirect
	fw := firewallConfig(cfg)
	if !fw.TCPRedirect || fw.QUICBlock {
		t.Fatalf("direct mode must redirect TCP without blocking QUIC: %+v", fw)
	}
	if fw.DNSHijack {
		t.Fatalf("DNS hijack must be off by default: %+v", fw)
	}
	cfg.Egress.Mode = config.EgressProxy
	fw = firewallConfig(cfg)
	if !fw.TCPRedirect || !fw.QUICBlock || fw.DNSHijack {
		t.Fatalf("proxy mode must redirect TCP and block QUIC without DNS hijack by default: %+v", fw)
	}
	cfg.DNS.Hijack = true
	fw = firewallConfig(cfg)
	if !fw.DNSHijack {
		t.Fatalf("explicit DNS hijack must be honored: %+v", fw)
	}
	cfg.Routing.Rules = []config.RoutingRule{
		{Type: config.RuleSrcIP, Value: "192.168.1.50", Action: config.RouteReject},
		{Type: config.RuleSrcIP, Value: "192.168.1.51", Action: config.EgressDirect},
	}
	fw = firewallConfig(cfg)
	if len(fw.BlockedSources) != 1 || fw.BlockedSources[0] != "192.168.1.50" {
		t.Fatalf("only rejected devices must reach firewall block list: %+v", fw.BlockedSources)
	}
}

func TestDNSOptionsFakeIPOnlyInProxyMode(t *testing.T) {
	cfg := config.Default()
	opts := dnsOptions(cfg, "", nil)
	if opts.FakeIPEnabled {
		t.Fatal("direct mode must not fake-ip")
	}
	cfg.Egress.Mode = config.EgressProxy
	opts = dnsOptions(cfg, "", nil)
	if !opts.FakeIPEnabled {
		t.Fatal("proxy mode must fake-ip by default")
	}
	cfg.DNS.FakeIP = false
	config.Normalize(cfg)
	opts = dnsOptions(cfg, "", nil)
	if !opts.FakeIPEnabled {
		t.Fatal("proxy mode must heal fake_ip=false back to enabled")
	}
}

func TestSetEgressValidates(t *testing.T) {
	a := &App{Cfg: config.Default(), Paths: config.Paths{ConfigFile: t.TempDir() + "/gateway.yaml"}}
	err := a.SetEgress(context.Background(), config.EgressConfig{
		Mode:  config.EgressProxy,
		Proxy: config.ProxyConfig{Type: "bogus", Host: "127.0.0.1", Port: 7897},
	}, false)
	if err == nil {
		t.Fatal("want validation error")
	}
	// direct mode saves without probing
	if err := a.SetEgress(context.Background(), config.EgressConfig{Mode: config.EgressDirect}, false); err != nil {
		t.Fatalf("direct SetEgress: %v", err)
	}
	if a.Cfg.Egress.Mode != config.EgressDirect {
		t.Fatalf("mode = %q", a.Cfg.Egress.Mode)
	}
	if _, err := config.LoadFrom(a.Paths.ConfigFile); err != nil {
		t.Fatalf("config should have been saved: %v", err)
	}
}

func TestHotspotStopPreservesMacDNS(t *testing.T) {
	plat := &fakePlatform{loopback: true}
	cfg := config.Default()
	cfg.Gateway.AccessMode = "hotspot"
	a := &App{Plat: plat, Cfg: cfg}
	if err := a.Stop(); err != nil {
		t.Fatal(err)
	}
	if plat.restoreCalled != 0 {
		t.Fatal("hotspot must not change Mac DNS, even if another proxy uses loopback")
	}
}

func TestSetProxyFailAction(t *testing.T) {
	cfgFile := t.TempDir() + "/gateway.yaml"
	initial := config.Default()
	if err := config.Save(initial, cfgFile); err != nil {
		t.Fatalf("Save: %v", err)
	}
	a := &App{Cfg: initial, Paths: config.Paths{ConfigFile: cfgFile}}
	if err := a.SetProxyFailAction("bogus"); err == nil {
		t.Fatal("expected error for invalid proxy fail action")
	}
	for _, action := range []string{config.ProxyFailReject, "keep-proxy", config.ProxyFailDirect} {
		if err := a.SetProxyFailAction(action); err != nil {
			t.Fatalf("SetProxyFailAction(%q): %v", action, err)
		}
		if a.Cfg.ProxyFailure.Action != action {
			t.Fatalf("action = %q, want %q", a.Cfg.ProxyFailure.Action, action)
		}
		loaded, err := config.LoadFrom(a.Paths.ConfigFile)
		if err != nil {
			t.Fatalf("LoadFrom: %v", err)
		}
		if loaded.ProxyFailure.Action != action {
			t.Fatalf("persisted action = %q, want %q", loaded.ProxyFailure.Action, action)
		}
	}
}

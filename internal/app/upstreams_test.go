package app

import (
	"bufio"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/tght/lan-proxy-gateway/internal/config"
	"github.com/tght/lan-proxy-gateway/internal/gateway"
	"github.com/tght/lan-proxy-gateway/internal/relay"
)

func selfSignedProxyTLS(t *testing.T) *tls.Config {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatalf("generate key: %v", err)
	}
	tmpl := &x509.Certificate{
		SerialNumber: big.NewInt(1),
		Subject:      pkix.Name{CommonName: "127.0.0.1"},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(time.Hour),
		KeyUsage:     x509.KeyUsageKeyEncipherment | x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		IPAddresses:  []net.IP{net.ParseIP("127.0.0.1")},
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &key.PublicKey, key)
	if err != nil {
		t.Fatalf("create cert: %v", err)
	}
	return &tls.Config{
		Certificates: []tls.Certificate{{Certificate: [][]byte{der}, PrivateKey: key}},
	}
}

func startMockConnectProxy(t *testing.T, tlsCfg *tls.Config, user, pass string, hits *atomic.Int32) (string, int) {
	t.Helper()
	var ln net.Listener
	var err error
	if tlsCfg != nil {
		ln, err = tls.Listen("tcp", "127.0.0.1:0", tlsCfg)
	} else {
		ln, err = net.Listen("tcp", "127.0.0.1:0")
	}
	if err != nil {
		t.Fatalf("listen proxy: %v", err)
	}
	t.Cleanup(func() { _ = ln.Close() })

	wantAuth := ""
	if user != "" || pass != "" {
		wantAuth = "Basic " + base64.StdEncoding.EncodeToString([]byte(user+":"+pass))
	}

	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func(client net.Conn) {
				defer client.Close()
				br := bufio.NewReader(client)
				req, err := http.ReadRequest(br)
				if err != nil || req.Method != http.MethodConnect {
					return
				}
				if wantAuth != "" && req.Header.Get("Proxy-Authorization") != wantAuth {
					_, _ = fmt.Fprint(client, "HTTP/1.1 407 Proxy Authentication Required\r\n\r\n")
					return
				}
				up, err := net.DialTimeout("tcp", req.Host, 3*time.Second)
				if err != nil {
					_, _ = fmt.Fprint(client, "HTTP/1.1 502 Bad Gateway\r\n\r\n")
					return
				}
				defer up.Close()
				if hits != nil {
					hits.Add(1)
				}
				_, _ = fmt.Fprint(client, "HTTP/1.1 200 Connection Established\r\n\r\n")
				done := make(chan struct{}, 2)
				go func() { _, _ = io.Copy(up, br); done <- struct{}{} }()
				go func() { _, _ = io.Copy(client, up); done <- struct{}{} }()
				<-done
			}(c)
		}
	}()
	host, portStr, _ := net.SplitHostPort(ln.Addr().String())
	port, _ := strconv.Atoi(portStr)
	return host, port
}

func newTestAppWithConfig(t *testing.T, cfg *config.Config) *App {
	t.Helper()
	dir := t.TempDir()
	cfgPath := dir + "/gateway.yaml"
	config.Normalize(cfg)
	if err := config.Save(cfg, cfgPath); err != nil {
		t.Fatalf("save config: %v", err)
	}
	return &App{
		Cfg:     cfg,
		Paths:   config.Paths{Root: dir, ConfigFile: cfgPath},
		Gateway: gateway.New(),
	}
}

func TestTestUpstreamChainedUsesPreviousNodeNetwork(t *testing.T) {
	// Local probe origin server
	originLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen origin: %v", err)
	}
	t.Cleanup(func() { _ = originLn.Close() })
	go func() {
		for {
			c, err := originLn.Accept()
			if err != nil {
				return
			}
			go func(conn net.Conn) {
				defer conn.Close()
				_, _ = fmt.Fprint(conn, "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nOK")
			}(c)
		}
	}()

	// Local mock egress identity HTTP server
	idSrv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = fmt.Fprint(w, `{"ip":"203.0.113.42","success":true,"country_code":"US","region":"California","city":"Los Angeles","connection":{"isp":"TestISP"}}`)
	}))
	t.Cleanup(idSrv.Close)

	oldProbe := upstreamProbeTarget
	oldIDURL := egressIdentityURL
	upstreamProbeTarget = originLn.Addr().String()
	egressIdentityURL = idSrv.URL
	t.Cleanup(func() {
		upstreamProbeTarget = oldProbe
		egressIdentityURL = oldIDURL
	})

	var outerHits, innerHits atomic.Int32
	outerHost, outerPort := startMockConnectProxy(t, nil, "", "", &outerHits)
	innerHost, innerPort := startMockConnectProxy(t, selfSignedProxyTLS(t), "alice", "secret", &innerHits)

	cfg := config.Default()
	cfg.Egress.Mode = config.EgressProxy
	cfg.Egress.Proxy = config.ProxyConfig{Type: config.ProxyTypeHTTP, Host: outerHost, Port: outerPort}
	cfg.Egress.Upstreams = []config.NamedUpstream{{
		Name:           "cc",
		Type:           config.ProxyTypeHTTP,
		Host:           innerHost,
		Port:           innerPort,
		Username:       "alice",
		Password:       "secret",
		TLS:            true,
		SkipCertVerify: true,
		Via:            config.UpstreamViaProxy,
	}}
	a := newTestAppWithConfig(t, cfg)

	// 1. Success path: both Probe AND lookupEgressIdentity MUST go through outer proxy.
	res := a.TestSavedUpstream(context.Background(), "cc")
	if !res.OK {
		t.Fatalf("expected chained TestSavedUpstream OK, got err=%q", res.Error)
	}
	if res.Via != config.UpstreamViaProxy || !res.ViaOK {
		t.Fatalf("expected via=proxy via_ok=true, got via=%q via_ok=%v", res.Via, res.ViaOK)
	}
	wantViaEP := fmt.Sprintf("http %s:%d", outerHost, outerPort)
	if res.ViaEndpoint != wantViaEP {
		t.Fatalf("expected via_endpoint=%q, got %q", wantViaEP, res.ViaEndpoint)
	}
	if res.EgressIdentity == nil || res.EgressIdentity.IP != "203.0.113.42" {
		t.Fatalf("expected egress identity 203.0.113.42, got %+v", res.EgressIdentity)
	}
	if outerHits.Load() != 2 || innerHits.Load() != 2 {
		t.Fatalf("expected outer=2 inner=2 (probe + identity via previous hop), got outer=%d inner=%d",
			outerHits.Load(), innerHits.Load())
	}

	// 2. Omitting Via in UpstreamInput inherits saved via="proxy" instead of leaking direct.
	outerBefore := outerHits.Load()
	inherited := a.TestUpstream(context.Background(), UpstreamInput{
		Name:           "cc",
		Type:           config.ProxyTypeHTTP,
		Host:           innerHost,
		Port:           innerPort,
		Username:       "alice",
		KeepPassword:   true,
		TLS:            true,
		SkipCertVerify: true,
		Via:            "",
	})
	if !inherited.OK || inherited.Via != config.UpstreamViaProxy || outerHits.Load() <= outerBefore {
		t.Fatalf("expected omitted Via to inherit saved via=proxy and use outer proxy, got %+v", inherited)
	}

	// 3. Target failure behind healthy previous hop reports ViaOK=true and clear message.
	badAuth := a.TestUpstream(context.Background(), UpstreamInput{
		Name:           "cc",
		Type:           config.ProxyTypeHTTP,
		Host:           innerHost,
		Port:           innerPort,
		Username:       "alice",
		Password:       "wrong",
		TLS:            true,
		SkipCertVerify: true,
		Via:            config.UpstreamViaProxy,
	})
	if badAuth.OK || !badAuth.ViaOK || !strings.Contains(badAuth.Error, "已通过前置主代理") {
		t.Fatalf("expected ViaOK=true with chained target error, got %+v", badAuth)
	}

	// 4. Unreachable previous hop reports ViaOK=false and clearly blames previous hop.
	deadLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	_, deadPortStr, _ := net.SplitHostPort(deadLn.Addr().String())
	deadPort, _ := strconv.Atoi(deadPortStr)
	_ = deadLn.Close()

	a.Cfg.Egress.Proxy.Port = deadPort
	deadVia := a.TestSavedUpstream(context.Background(), "cc")
	if deadVia.OK || deadVia.ViaOK || !strings.Contains(deadVia.Error, "前置主代理") {
		t.Fatalf("expected ViaOK=false with previous hop error, got %+v", deadVia)
	}
}

func TestUpstreamGroupsSwitchAndActiveDegradeToPrimaryProxy(t *testing.T) {
	originLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = originLn.Close() })
	go func() {
		for {
			c, err := originLn.Accept()
			if err != nil {
				return
			}
			go func(conn net.Conn) {
				defer conn.Close()
				_, _ = fmt.Fprint(conn, "HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nOK")
			}(c)
		}
	}()

	var primaryHits, ccHits, usHits atomic.Int32
	primaryHost, primaryPort := startMockConnectProxy(t, nil, "", "", &primaryHits)
	ccHost, ccPort := startMockConnectProxy(t, nil, "", "", &ccHits)
	usHost, usPort := startMockConnectProxy(t, nil, "", "", &usHits)

	cfg := config.Default()
	cfg.Egress.Mode = config.EgressProxy
	cfg.Egress.Proxy = config.ProxyConfig{Type: config.ProxyTypeHTTP, Host: primaryHost, Port: primaryPort}
	cfg.Egress.Upstreams = []config.NamedUpstream{
		{Name: "cc", Type: config.ProxyTypeHTTP, Host: ccHost, Port: ccPort, Via: config.UpstreamViaProxy},
		{Name: "us", Type: config.ProxyTypeHTTP, Host: usHost, Port: usPort, Via: config.UpstreamViaProxy},
	}
	cfg.Egress.UpstreamGroups = []config.UpstreamGroup{
		{Name: "ai", Enabled: config.BoolPtr(true), Active: "cc", Members: []string{"cc", "us"}},
	}
	cfg.Routing.Rules = []config.RoutingRule{
		{Type: config.RuleDomainSuffix, Value: "openai.com", Action: "proxy:ai", Group: "AI"},
	}
	a := newTestAppWithConfig(t, cfg)

	dialWithCurrentConfig := func() (relay.ConnInfo, error) {
		srv := relay.New(relay.Options{})
		direct, proxy, named, rules := buildRoutingArgs(a.getCfg())
		srv.SetRoutingWithNamed(a.getCfg().Egress.Mode, direct, proxy, named, rules)
		c, err := srv.DialExplicit(context.Background(), "192.168.12.50", originLn.Addr().String())
		if err != nil {
			return relay.ConnInfo{}, err
		}
		_ = c.Close()
		// Also test matching domain "api.openai.com" via fake-style target? No, DialExplicit routes by host.
		return relay.ConnInfo{}, nil
	}
	_ = dialWithCurrentConfig

	// Test buildNamedDialers + relay routing with domain "api.openai.com" pointing to origin via mock primary/cc/us
	verifyRoute := func(wantPrimaryDelta, wantCCDelta, wantUSDelta int32, wantEndpointSubstr string, wantFallback bool) {
		t.Helper()
		p0, c0, u0 := primaryHits.Load(), ccHits.Load(), usHits.Load()
		srv := relay.New(relay.Options{})
		direct, proxy, named, rules := buildRoutingArgs(a.getCfg())
		// Route origin's host IP through proxy:ai for real end-to-end dial
		rules = append([]relay.RouteRule{{Type: "ip-cidr", Value: "127.0.0.1/32", Action: "proxy:ai"}}, rules...)
		srv.SetRoutingWithNamed(a.getCfg().Egress.Mode, direct, proxy, named, rules)

		conn, err := srv.DialExplicit(context.Background(), "192.168.12.50", originLn.Addr().String())
		if err != nil {
			t.Fatalf("DialExplicit failed: %v", err)
		}
		_ = conn.Close()

		if got := primaryHits.Load() - p0; got != wantPrimaryDelta {
			t.Fatalf("primary hits delta=%d, want %d", got, wantPrimaryDelta)
		}
		if got := ccHits.Load() - c0; got != wantCCDelta {
			t.Fatalf("cc hits delta=%d, want %d", got, wantCCDelta)
		}
		if got := usHits.Load() - u0; got != wantUSDelta {
			t.Fatalf("us hits delta=%d, want %d", got, wantUSDelta)
		}
		snap := srv.Tracker().Snapshot()
		if len(snap.Recent) == 0 {
			t.Fatalf("expected recent connection entry")
		}
		rec := snap.Recent[0]
		if rec.Fallback != wantFallback {
			t.Fatalf("expected Fallback=%v, got %+v", wantFallback, rec)
		}
		if wantEndpointSubstr != "" && !strings.Contains(rec.ProxyEndpoint, wantEndpointSubstr) {
			t.Fatalf("expected ProxyEndpoint containing %q, got %q", wantEndpointSubstr, rec.ProxyEndpoint)
		}
		if wantEndpointSubstr == "" && strings.Contains(rec.ProxyEndpoint, "→") {
			t.Fatalf("expected degraded primary endpoint, got %q", rec.ProxyEndpoint)
		}
	}

	// 1. Enabled with active=cc -> primary + cc
	verifyRoute(1, 1, 0, "ai→cc · ", false)

	// 2. Switch active to us -> primary + us (no rule changes!)
	if err := a.SelectUpstreamGroupActive("ai", "us"); err != nil {
		t.Fatalf("SelectUpstreamGroupActive: %v", err)
	}
	verifyRoute(1, 0, 1, "ai→us · ", false)

	// 3. Disable group -> actively degrades straight to primary proxy (0 chained hits, Fallback=false!)
	if err := a.SetUpstreamGroupEnabled("ai", false); err != nil {
		t.Fatalf("SetUpstreamGroupEnabled(false): %v", err)
	}
	verifyRoute(1, 0, 0, "", false)

	// 4. Re-enable group -> restores previously selected member (us)!
	if err := a.SetUpstreamGroupEnabled("ai", true); err != nil {
		t.Fatalf("SetUpstreamGroupEnabled(true): %v", err)
	}
	verifyRoute(1, 0, 1, "ai→us · ", false)
}

func TestSwitchAndCopyRoutingAction(t *testing.T) {
	cfg := config.Default()
	cfg.Egress.Mode = config.EgressProxy
	cfg.Egress.Proxy = config.ProxyConfig{Type: config.ProxyTypeHTTP, Host: "127.0.0.1", Port: 7897}
	cfg.Egress.Upstreams = []config.NamedUpstream{
		{Name: "cc", Type: config.ProxyTypeHTTP, Host: "a.example.com", Port: 4443, Via: config.UpstreamViaProxy},
		{Name: "us", Type: config.ProxyTypeSOCKS5, Host: "b.example.com", Port: 1080, Via: config.UpstreamViaProxy},
	}
	cfg.Egress.UpstreamGroups = []config.UpstreamGroup{
		{Name: "ai", Enabled: config.BoolPtr(true), Active: "cc", Members: []string{"cc", "us"}},
	}
	cfg.Routing.Rules = []config.RoutingRule{
		{Type: config.RuleDomainSuffix, Value: "openai.com", Action: "proxy:cc", Group: "OpenAI"},
		{Type: config.RuleDomainSuffix, Value: "claude.ai", Action: "proxy:cc", Group: "Claude"},
		{Type: config.RuleDomainSuffix, Value: "google.com", Action: "proxy", Group: "Google"},
	}
	a := newTestAppWithConfig(t, cfg)

	// Copy rules from proxy:cc to proxy:us
	cpRes, err := a.CopyRoutingAction("proxy:cc", "proxy:us", "")
	if err != nil {
		t.Fatalf("CopyRoutingAction: %v", err)
	}
	if cpRes.Affected != 2 || cpRes.Skipped != 0 {
		t.Fatalf("expected copied=2 skipped=0, got %+v", cpRes)
	}
	// Copying again skips duplicates cleanly
	cpAgain, err := a.CopyRoutingAction("proxy:cc", "proxy:us", "")
	if err != nil {
		t.Fatalf("second CopyRoutingAction: %v", err)
	}
	if cpAgain.Affected != 0 || cpAgain.Skipped != 2 {
		t.Fatalf("expected copied=0 skipped=2, got %+v", cpAgain)
	}

	// Switch all proxy:cc rules to group proxy:ai
	swRes, err := a.SwitchRoutingAction("proxy:cc", "proxy:ai")
	if err != nil {
		t.Fatalf("SwitchRoutingAction: %v", err)
	}
	if swRes.Affected != 2 {
		t.Fatalf("expected switched=2, got %+v", swRes)
	}
	reloaded, err := config.LoadFrom(a.Paths.ConfigFile)
	if err != nil {
		t.Fatalf("reload config: %v", err)
	}
	if reloaded.Routing.Rules[0].Action != "proxy:ai" || reloaded.Routing.Rules[1].Action != "proxy:ai" || reloaded.Routing.Rules[2].Action != "proxy" {
		t.Fatalf("unexpected rules after switch: %+v", reloaded.Routing.Rules)
	}
	if reloaded.Routing.Rules[3].Action != "proxy:us" || reloaded.Routing.Rules[3].Group != "OpenAI · us" {
		t.Fatalf("unexpected copied rule[3]: %+v", reloaded.Routing.Rules[3])
	}
}

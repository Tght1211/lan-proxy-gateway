package relay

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
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func selfSignedTLSConfig(t *testing.T, dnsName string) *tls.Config {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatalf("generate key: %v", err)
	}
	tmpl := &x509.Certificate{
		SerialNumber: big.NewInt(1),
		Subject:      pkix.Name{CommonName: dnsName},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(time.Hour),
		KeyUsage:     x509.KeyUsageKeyEncipherment | x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		DNSNames:     []string{dnsName},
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

func startTestConnectProxy(t *testing.T, tlsCfg *tls.Config, wantUser, wantPass string, hits *atomic.Int32) string {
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
	if wantUser != "" || wantPass != "" {
		wantAuth = "Basic " + base64.StdEncoding.EncodeToString([]byte(wantUser+":"+wantPass))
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
	return ln.Addr().String()
}

func TestChainedHTTPSConnectDialerAndRouting(t *testing.T) {
	// Origin server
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

	var outerHits, innerHits atomic.Int32
	outerAddr := startTestConnectProxy(t, nil, "", "", &outerHits)
	innerAddr := startTestConnectProxy(t, selfSignedTLSConfig(t, "landing.example.com"), "testuser", "testpass", &innerHits)

	outerDialer := NewHTTPConnectDialer(outerAddr, "", "", 5*time.Second)
	chainedDialer := NewHTTPConnectDialerWithOptions(HTTPConnectOptions{
		Addr:           innerAddr,
		Username:       "testuser",
		Password:       "testpass",
		TLS:            true,
		SkipCertVerify: true,
		ServerName:     "landing.example.com",
		Timeout:        5 * time.Second,
		Forward:        outerDialer,
	})

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := Probe(ctx, chainedDialer, originLn.Addr().String()); err != nil {
		t.Fatalf("chained Probe failed: %v", err)
	}
	if outerHits.Load() != 1 || innerHits.Load() != 1 {
		t.Fatalf("expected outer=1 inner=1 hits, got outer=%d inner=%d", outerHits.Load(), innerHits.Load())
	}

	// Verify routing policy & DialExplicit with named chained proxy + endpoint telemetry
	var primaryCalled, chainCalled, directCalled atomic.Int32
	makeMock := func(counter *atomic.Int32) Dialer {
		return dialerFunc(func(ctx context.Context, network, addr string) (net.Conn, error) {
			counter.Add(1)
			return net.DialTimeout("tcp", originLn.Addr().String(), 2*time.Second)
		})
	}
	srv := New(Options{})
	srv.SetRoutingWithNamed("proxy", makeMock(&directCalled), makeMock(&primaryCalled), map[string]NamedDialer{
		"cc": {Dialer: makeMock(&chainCalled), Endpoint: "cc · landing.example.com:4443"},
	}, []RouteRule{
		{Type: "domain-suffix", Value: "openai.com", Action: "proxy:cc"},
		{Type: "domain-suffix", Value: "cn.example", Action: "direct"},
	})
	// Even if global primary proxy monitor reports outage, explicit named chain must NOT leak to direct.
	srv.ReportProxyProbe(false)
	srv.ReportProxyProbe(false)
	srv.ReportProxyProbe(false)

	c, err := srv.DialExplicit(context.Background(), "192.168.12.50", "api.openai.com:443")
	if err != nil {
		t.Fatalf("DialExplicit openai failed: %v", err)
	}
	_ = c.Close()
	if chainCalled.Load() != 1 || directCalled.Load() != 0 {
		t.Fatalf("expected chain=1 direct=0, got chain=%d direct=%d", chainCalled.Load(), directCalled.Load())
	}
	snap := srv.Tracker().Snapshot()
	foundEndpoint := false
	for _, info := range snap.Recent {
		if info.DstHost == "api.openai.com" && strings.Contains(info.ProxyEndpoint, "cc · landing.example.com:4443") {
			foundEndpoint = true
		}
	}
	if !foundEndpoint {
		t.Fatalf("expected ProxyEndpoint labeled with cc in recent connections, got %+v", snap.Recent)
	}
}

func TestChainedProxyFallbackToPrimaryProxy(t *testing.T) {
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

	var primaryCalled, brokenChainCalled, directCalled atomic.Int32
	primaryDialer := dialerFunc(func(ctx context.Context, network, addr string) (net.Conn, error) {
		primaryCalled.Add(1)
		return net.DialTimeout("tcp", originLn.Addr().String(), 2*time.Second)
	})
	brokenChainDialer := dialerFunc(func(ctx context.Context, network, addr string) (net.Conn, error) {
		brokenChainCalled.Add(1)
		return nil, fmt.Errorf("chained node unreachable")
	})
	directDialer := dialerFunc(func(ctx context.Context, network, addr string) (net.Conn, error) {
		directCalled.Add(1)
		return net.DialTimeout("tcp", originLn.Addr().String(), 2*time.Second)
	})

	srv := New(Options{})
	srv.SetRoutingWithNamed("proxy", directDialer, primaryDialer, map[string]NamedDialer{
		"cc": {Dialer: brokenChainDialer, Endpoint: "cc · dead.example.com:4443"},
	}, []RouteRule{
		{Type: "domain-suffix", Value: "claude.ai", Action: "proxy:cc"},
	})

	c, err := srv.DialExplicit(context.Background(), "192.168.12.50", "claude.ai:443")
	if err != nil {
		t.Fatalf("expected fallback to primary proxy when chained node fails, got err=%v", err)
	}
	_ = c.Close()
	if brokenChainCalled.Load() != 1 || primaryCalled.Load() != 1 || directCalled.Load() != 0 {
		t.Fatalf("expected brokenChain=1 primary=1 direct=0, got chain=%d primary=%d direct=%d",
			brokenChainCalled.Load(), primaryCalled.Load(), directCalled.Load())
	}
	snap := srv.Tracker().Snapshot()
	var matched *ConnInfo
	for i := range snap.Recent {
		if snap.Recent[i].DstHost == "claude.ai" {
			matched = &snap.Recent[i]
			break
		}
	}
	if matched == nil {
		t.Fatalf("expected claude.ai in recent connections")
	}
	if !matched.ViaProxy || !matched.Fallback {
		t.Fatalf("expected ViaProxy=true and Fallback=true, got %+v", matched)
	}
	if strings.Contains(matched.ProxyEndpoint, "dead.example.com") {
		t.Fatalf("expected degraded ProxyEndpoint to reflect primary proxy, not dead chain: %q", matched.ProxyEndpoint)
	}
}

package httpproxy

import (
	"context"
	"encoding/base64"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"

	"gopkg.in/yaml.v3"
)

func basicAuthHeader(user, pass string) string {
	return "Basic " + base64.StdEncoding.EncodeToString([]byte(user+":"+pass))
}

func parseClashYAML(t *testing.T, body []byte) clashSubscriptionConfig {
	t.Helper()
	var doc clashSubscriptionConfig
	if err := yaml.Unmarshal(body, &doc); err != nil {
		t.Fatalf("invalid YAML: %v\n%s", err, string(body))
	}
	return doc
}

func TestClashSubscriptionLoopbackBypassAndTunnelSecurity(t *testing.T) {
	s := New(func(context.Context, string, string) (net.Conn, error) {
		t.Fatal("subscription download must not dial upstream")
		return nil, fmt.Errorf("unexpected dial")
	}, Credentials{
		Username:      "alice",
		Password:      "secret-pass",
		AuthBypassIPs: []string{"127.0.0.1", "192.168.12.50"},
	})

	// 1. Loopback client fetching loopback Host succeeds without credentials and embeds none.
	for _, tc := range []struct {
		host       string
		wantServer string
		wantPort   int
	}{
		{"127.0.0.1:17890", "127.0.0.1", 17890},
		{"localhost:17890", "localhost", 17890},
		{"[::1]:17890", "::1", 17890},
	} {
		r := httptest.NewRequest("GET", "/clash.yaml", nil)
		r.Host = tc.host
		r.RemoteAddr = "127.0.0.1:54321"
		w := httptest.NewRecorder()
		s.ServeHTTP(w, r)
		if w.Code != http.StatusOK {
			t.Fatalf("loopback %s: got %d (%s)", tc.host, w.Code, w.Body.String())
		}
		if w.Header().Get("Cache-Control") != "no-store" || !strings.Contains(w.Header().Get("Content-Type"), "text/yaml") {
			t.Fatalf("unexpected headers: %v", w.Header())
		}
		if strings.Contains(w.Body.String(), "secret-pass") || strings.Contains(w.Body.String(), "alice") {
			t.Fatalf("unauthenticated response leaked credentials:\n%s", w.Body.String())
		}
		doc := parseClashYAML(t, w.Body.Bytes())
		if len(doc.Proxies) != 1 || doc.Proxies[0].Name != "lan-proxy-gateway" || doc.Proxies[0].Server != tc.wantServer || doc.Proxies[0].Port != tc.wantPort {
			t.Fatalf("unexpected proxy: %+v", doc.Proxies)
		}
		if doc.Proxies[0].Username != "" || doc.Proxies[0].Password != "" {
			t.Fatalf("expected empty credentials, got %+v", doc.Proxies[0])
		}
		if len(doc.ProxyGroups) != 1 || len(doc.ProxyGroups[0].Proxies) < 1 || doc.ProxyGroups[0].Proxies[0] != doc.Proxies[0].Name {
			t.Fatalf("unexpected proxy-groups: %+v", doc.ProxyGroups)
		}
	}

	// 2. Local TCP tunnel (peer=127.0.0.1) with external Host MUST require auth (401), never bypass.
	r := httptest.NewRequest("GET", "/clash.yaml", nil)
	r.Host = "tunnel.example.com:41853"
	r.RemoteAddr = "127.0.0.1:54321"
	w := httptest.NewRecorder()
	s.ServeHTTP(w, r)
	if w.Code != http.StatusUnauthorized || w.Header().Get("WWW-Authenticate") == "" {
		t.Fatalf("external tunnel Host bypassed auth: %d %v", w.Code, w.Header())
	}
	if strings.Contains(w.Body.String(), "secret-pass") {
		t.Fatal("401 leaked credentials")
	}

	// 3. Same external Host with valid Basic Auth succeeds and embeds credentials.
	r = httptest.NewRequest("GET", "/clash.yaml", nil)
	r.Host = "tunnel.example.com:41853"
	r.RemoteAddr = "127.0.0.1:54321"
	r.Header.Set("Authorization", basicAuthHeader("alice", "secret-pass"))
	w = httptest.NewRecorder()
	s.ServeHTTP(w, r)
	if w.Code != http.StatusOK {
		t.Fatalf("authenticated tunnel failed: %d %s", w.Code, w.Body.String())
	}
	doc := parseClashYAML(t, w.Body.Bytes())
	if len(doc.Proxies) != 1 || doc.Proxies[0].Name != "lan-proxy-gateway" || doc.Proxies[0].Server != "tunnel.example.com" || doc.Proxies[0].Port != 41853 || doc.Proxies[0].Username != "alice" || doc.Proxies[0].Password != "secret-pass" {
		t.Fatalf("unexpected authenticated proxy: %+v", doc.Proxies)
	}

	// 4. Explicitly supplied WRONG Basic Auth fails even on bypassed loopback.
	r = httptest.NewRequest("GET", "/clash.yaml", nil)
	r.Host = "127.0.0.1:17890"
	r.RemoteAddr = "127.0.0.1:54321"
	r.Header.Set("Authorization", basicAuthHeader("alice", "wrong"))
	w = httptest.NewRecorder()
	s.ServeHTTP(w, r)
	if w.Code != http.StatusUnauthorized {
		t.Fatalf("wrong credentials accepted: %d", w.Code)
	}

	// 5. Proxy-Authorization must NOT authenticate origin /clash.yaml downloads.
	r = httptest.NewRequest("GET", "/clash.yaml", nil)
	r.Host = "192.168.12.100:17890"
	r.RemoteAddr = "192.168.12.51:12345"
	r.Header.Set("Proxy-Authorization", basicAuthHeader("alice", "secret-pass"))
	w = httptest.NewRecorder()
	s.ServeHTTP(w, r)
	if w.Code != http.StatusUnauthorized {
		t.Fatalf("Proxy-Authorization accepted as origin auth: %d", w.Code)
	}

	// 6. Explicitly whitelisted non-loopback LAN peer succeeds without auth and embeds no password.
	r = httptest.NewRequest("GET", "/clash.yaml", nil)
	r.Host = "192.168.12.100:17890"
	r.RemoteAddr = "192.168.12.50:12345"
	w = httptest.NewRecorder()
	s.ServeHTTP(w, r)
	if w.Code != http.StatusOK {
		t.Fatalf("bypassed LAN peer failed: %d %s", w.Code, w.Body.String())
	}
	doc = parseClashYAML(t, w.Body.Bytes())
	if doc.Proxies[0].Name != "lan-proxy-gateway" || doc.Proxies[0].Server != "192.168.12.100" || doc.Proxies[0].Username != "" || doc.Proxies[0].Password != "" {
		t.Fatalf("unexpected bypassed LAN proxy: %+v", doc.Proxies[0])
	}

	// 7. Forwarded absolute proxy URL to /clash.yaml must NOT hit subscription handler.
	r = httptest.NewRequest("GET", "http://example.com/clash.yaml", nil)
	r.RemoteAddr = "192.168.12.51:12345"
	w = httptest.NewRecorder()
	s.ServeHTTP(w, r)
	if w.Code != http.StatusProxyAuthRequired {
		t.Fatalf("forward request bypassed proxy auth: %d", w.Code)
	}

	// 8. Public IP is rejected with 403.
	r = httptest.NewRequest("GET", "/clash.yaml", nil)
	r.Host = "127.0.0.1:17890"
	r.RemoteAddr = "8.8.8.8:12345"
	w = httptest.NewRecorder()
	s.ServeHTTP(w, r)
	if w.Code != http.StatusForbidden {
		t.Fatalf("public IP accepted: %d", w.Code)
	}
}

func TestClashSubscriptionNoAuthAndNonBypassedLoopback(t *testing.T) {
	// Auth disabled -> no credentials required, none embedded.
	sNoAuth := New(nil, Credentials{})
	r := httptest.NewRequest("GET", "/clash.yaml", nil)
	r.Host = "192.168.12.100:17890"
	r.RemoteAddr = "192.168.12.20:1234"
	w := httptest.NewRecorder()
	sNoAuth.ServeHTTP(w, r)
	if w.Code != http.StatusOK {
		t.Fatalf("no-auth mode failed: %d", w.Code)
	}
	doc := parseClashYAML(t, w.Body.Bytes())
	if doc.Proxies[0].Username != "" || doc.Proxies[0].Password != "" {
		t.Fatalf("unexpected credentials in no-auth mode: %+v", doc.Proxies[0])
	}

	// Auth enabled, loopback NOT in bypass list -> 401 without auth, 200 with auth.
	sStrict := New(nil, Credentials{Username: "u", Password: "p"})
	r = httptest.NewRequest("GET", "/clash.yaml", nil)
	r.Host = "127.0.0.1:17890"
	r.RemoteAddr = "127.0.0.1:1234"
	w = httptest.NewRecorder()
	sStrict.ServeHTTP(w, r)
	if w.Code != http.StatusUnauthorized {
		t.Fatalf("non-bypassed loopback bypassed auth: %d", w.Code)
	}
	r.Header.Set("Authorization", basicAuthHeader("u", "p"))
	w = httptest.NewRecorder()
	sStrict.ServeHTTP(w, r)
	if w.Code != http.StatusOK {
		t.Fatalf("authenticated loopback failed: %d", w.Code)
	}
	doc = parseClashYAML(t, w.Body.Bytes())
	if doc.Proxies[0].Username != "u" || doc.Proxies[0].Password != "p" {
		t.Fatalf("expected embedded credentials, got %+v", doc.Proxies[0])
	}
}

func TestClashSubscriptionModesNamesHostsAndMethods(t *testing.T) {
	s := New(nil, Credentials{})

	// Default rule mode includes GEOIP,CN,DIRECT.
	r := httptest.NewRequest("GET", "/clash.yaml", nil)
	r.Host = "127.0.0.1:17890"
	r.RemoteAddr = "127.0.0.1:1"
	w := httptest.NewRecorder()
	s.ServeHTTP(w, r)
	doc := parseClashYAML(t, w.Body.Bytes())
	if !strings.Contains(strings.Join(doc.Rules, "\n"), "GEOIP,CN,DIRECT") {
		t.Fatalf("rule mode missing GEOIP,CN,DIRECT: %v", doc.Rules)
	}

	// Gateway mode omits GEOIP,CN,DIRECT and supports custom proxy name.
	r = httptest.NewRequest("GET", "/clash.yaml?mode=gateway&name="+url.QueryEscape("🏠 本机网关"), nil)
	r.Host = "127.0.0.1:17890"
	r.RemoteAddr = "127.0.0.1:1"
	w = httptest.NewRecorder()
	s.ServeHTTP(w, r)
	if w.Code != http.StatusOK {
		t.Fatalf("gateway mode failed: %d %s", w.Code, w.Body.String())
	}
	doc = parseClashYAML(t, w.Body.Bytes())
	if strings.Contains(strings.Join(doc.Rules, "\n"), "GEOIP,CN,DIRECT") {
		t.Fatalf("gateway mode should omit GEOIP,CN,DIRECT: %v", doc.Rules)
	}
	if doc.Proxies[0].Name != "🏠 本机网关" || doc.ProxyGroups[0].Proxies[0] != "🏠 本机网关" {
		t.Fatalf("custom name not applied: %+v %+v", doc.Proxies[0], doc.ProxyGroups[0])
	}

	// Invalid mode / name / host / method rejected.
	for _, target := range []string{
		"/clash.yaml?mode=unknown",
		"/clash.yaml?name=" + strings.Repeat("a", 65),
		"/clash.yaml?name=bad%0Aname",
	} {
		r = httptest.NewRequest("GET", target, nil)
		r.Host = "127.0.0.1:17890"
		r.RemoteAddr = "127.0.0.1:1"
		w = httptest.NewRecorder()
		s.ServeHTTP(w, r)
		if w.Code != http.StatusBadRequest {
			t.Fatalf("expected 400 for %s, got %d", target, w.Code)
		}
	}
	for _, host := range []string{"bad\"host:17890", "user:password@host:80", "host:0", "host:65536", "host/path:80"} {
		r = httptest.NewRequest("GET", "/clash.yaml", nil)
		r.Host = host
		r.RemoteAddr = "127.0.0.1:1"
		w = httptest.NewRecorder()
		s.ServeHTTP(w, r)
		if w.Code != http.StatusBadRequest {
			t.Fatalf("accepted unsafe host %q: %d", host, w.Code)
		}
	}
	for _, method := range []string{"HEAD", "POST"} {
		r = httptest.NewRequest(method, "/clash.yaml", nil)
		r.Host = "127.0.0.1:17890"
		r.RemoteAddr = "127.0.0.1:1"
		w = httptest.NewRecorder()
		s.ServeHTTP(w, r)
		if method == "HEAD" && (w.Code != http.StatusOK || w.Body.Len() != 0 || w.Header().Get("Content-Length") == "") {
			t.Fatalf("invalid HEAD: %d len=%d cl=%q", w.Code, w.Body.Len(), w.Header().Get("Content-Length"))
		}
		if method == "POST" && w.Code != http.StatusMethodNotAllowed {
			t.Fatalf("accepted POST: %d", w.Code)
		}
	}
}

func TestClashSubscriptionEndToEndURLUserInfo(t *testing.T) {
	_, addr := startProxy(t, Credentials{
		Username:      "alice",
		Password:      "p@ss:word",
		AuthBypassIPs: []string{"127.0.0.1"},
	})
	client := &http.Client{Transport: &http.Transport{Proxy: nil}}

	// Unauthenticated loopback URL
	resp, err := client.Get(addr + "/clash.yaml")
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("loopback GET failed: %d %s", resp.StatusCode, string(body))
	}
	doc := parseClashYAML(t, body)
	if doc.Proxies[0].Username != "" || doc.Proxies[0].Password != "" {
		t.Fatalf("expected no credentials, got %+v", doc.Proxies[0])
	}

	// Authenticated URL with special chars in password via URL userinfo
	u, _ := url.Parse(addr + "/clash.yaml")
	u.User = url.UserPassword("alice", "p@ss:word")
	resp, err = client.Get(u.String())
	if err != nil {
		t.Fatal(err)
	}
	body, _ = io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("authenticated GET failed: %d %s", resp.StatusCode, string(body))
	}
	doc = parseClashYAML(t, body)
	if doc.Proxies[0].Username != "alice" || doc.Proxies[0].Password != "p@ss:word" {
		t.Fatalf("credentials mismatch after YAML roundtrip: %+v", doc.Proxies[0])
	}
}

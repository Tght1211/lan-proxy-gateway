package config

import (
	"strings"
	"testing"
)

func TestNamedUpstreamsParseAndValidate(t *testing.T) {
	raw := `
version: 4
gateway:
  enabled: true
egress:
  mode: proxy
  proxy:
    type: http
    host: 127.0.0.1
    port: 7897
  upstreams:
    - name: CC
      type: https
      host: landing.example.com
      port: 4443
      username: alice
      password: secret
      skip_cert_verify: true
      via: PROXY
routing:
  rules:
    - type: domain-suffix
      value: openai.com
      action: proxy:cc
      group: AI 链式出口
`
	cfg, err := Parse([]byte(raw))
	if err != nil {
		t.Fatalf("Parse failed: %v", err)
	}
	if len(cfg.Egress.Upstreams) != 1 {
		t.Fatalf("expected 1 upstream, got %d", len(cfg.Egress.Upstreams))
	}
	u := cfg.Egress.Upstreams[0]
	if u.Name != "cc" {
		t.Errorf("expected normalized name cc, got %q", u.Name)
	}
	if u.Type != ProxyTypeHTTP || !u.TLS || !u.SkipCertVerify {
		t.Errorf("expected https normalized to http+tls, got %+v", u)
	}
	if u.Via != UpstreamViaProxy {
		t.Errorf("expected via=proxy, got %q", u.Via)
	}
	if cfg.Routing.Rules[0].Action != "proxy:cc" {
		t.Errorf("expected rule action proxy:cc, got %q", cfg.Routing.Rules[0].Action)
	}
}

func TestNamedUpstreamsRejectUnknownRuleTarget(t *testing.T) {
	raw := `
version: 4
gateway:
  enabled: true
egress:
  mode: proxy
  proxy:
    type: http
    host: 127.0.0.1
    port: 7897
routing:
  rules:
    - type: domain-suffix
      value: openai.com
      action: proxy:missing
`
	_, err := Parse([]byte(raw))
	if err == nil || !strings.Contains(err.Error(), "不存在的扩展节点") {
		t.Fatalf("expected unknown upstream error, got %v", err)
	}
}

func TestNamedUpstreamsRejectDuplicateOrReservedName(t *testing.T) {
	cases := []struct {
		name string
		yaml string
		want string
	}{
		{
			name: "reserved",
			yaml: `
version: 4
egress:
  mode: direct
  upstreams:
    - name: direct
      type: http
      host: 1.2.3.4
      port: 8080
`,
			want: "不合法",
		},
		{
			name: "duplicate",
			yaml: `
version: 4
egress:
  mode: direct
  upstreams:
    - name: cc
      type: http
      host: 1.2.3.4
      port: 8080
    - name: cc
      type: socks5
      host: 5.6.7.8
      port: 1080
`,
			want: "重复节点名",
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			_, err := Parse([]byte(tc.yaml))
			if err == nil || !strings.Contains(err.Error(), tc.want) {
				t.Fatalf("expected error containing %q, got %v", tc.want, err)
			}
		})
	}
}

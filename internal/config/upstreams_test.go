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

func TestUpstreamGroupsParseNormalizeAndValidate(t *testing.T) {
	raw := `
version: 4
egress:
  mode: proxy
  proxy:
    type: http
    host: 127.0.0.1
    port: 7897
  upstreams:
    - name: cc
      type: https
      host: landing1.example.com
      port: 4443
      via: proxy
    - name: us
      type: socks5
      host: landing2.example.com
      port: 1080
      via: proxy
  upstream_groups:
    - name: AI
      members: [CC, us, cc]
    - name: backup
      enabled: false
      active: us
      members: [cc, us]
routing:
  rules:
    - type: domain-suffix
      value: openai.com
      action: proxy:ai
    - type: domain-suffix
      value: claude.ai
      action: proxy:backup
`
	cfg, err := Parse([]byte(raw))
	if err != nil {
		t.Fatalf("Parse failed: %v", err)
	}
	if len(cfg.Egress.UpstreamGroups) != 2 {
		t.Fatalf("expected 2 groups, got %d", len(cfg.Egress.UpstreamGroups))
	}
	g0 := cfg.Egress.UpstreamGroups[0]
	if g0.Name != "ai" || !g0.IsEnabled() || g0.Active != "cc" {
		t.Fatalf("unexpected group[0]: %+v", g0)
	}
	if len(g0.Members) != 2 || g0.Members[0] != "cc" || g0.Members[1] != "us" {
		t.Fatalf("expected deduplicated members [cc us], got %v", g0.Members)
	}
	g1 := cfg.Egress.UpstreamGroups[1]
	if g1.Name != "backup" || g1.IsEnabled() || g1.Active != "us" {
		t.Fatalf("unexpected group[1]: %+v", g1)
	}
}

func TestUpstreamGroupsValidationErrors(t *testing.T) {
	cases := []struct {
		name string
		yaml string
		want string
	}{
		{
			name: "collide with node name",
			yaml: `
version: 4
egress:
  mode: direct
  upstreams:
    - name: cc
      type: http
      host: 1.2.3.4
      port: 8080
  upstream_groups:
    - name: cc
      members: [cc]
`,
			want: "与扩展节点同名",
		},
		{
			name: "unknown member",
			yaml: `
version: 4
egress:
  mode: direct
  upstreams:
    - name: cc
      type: http
      host: 1.2.3.4
      port: 8080
  upstream_groups:
    - name: ai
      members: [cc, ghost]
`,
			want: "引用了不存在的扩展节点",
		},
		{
			name: "active not in members",
			yaml: `
version: 4
egress:
  mode: direct
  upstreams:
    - name: cc
      type: http
      host: 1.2.3.4
      port: 8080
    - name: us
      type: socks5
      host: 5.6.7.8
      port: 1080
  upstream_groups:
    - name: ai
      active: us
      members: [cc]
`,
			want: "active 必须是组内成员",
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

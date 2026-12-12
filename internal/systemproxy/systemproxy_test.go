package systemproxy

import "testing"

func TestParseProxyOutput(t *testing.T) {
	got := parseProxyOutput("Enabled: Yes\nServer: 127.0.0.1\nPort: 7897\nAuthenticated Proxy Enabled: 0\n")
	if !got.Enabled || got.Host != "127.0.0.1" || got.Port != 7897 {
		t.Fatalf("unexpected proxy: %+v", got)
	}
}

func TestStatusSummary(t *testing.T) {
	status := Status{Services: []Service{
		{Name: "Ethernet"},
		{Name: "Wi-Fi", Mode: ModeSOCKS5, Enabled: true, Host: "127.0.0.1", Port: 7897},
	}}
	if got := status.Summary(); got != "socks5 127.0.0.1:7897" {
		t.Fatalf("summary = %q", got)
	}
}

func TestParseScutilProxyOutput(t *testing.T) {
	raw := `<dictionary> {
  HTTPEnable : 1
  HTTPPort : 17890
  HTTPProxy : 127.0.0.1
  HTTPSEnable : 1
  HTTPSPort : 17890
  HTTPSProxy : 127.0.0.1
  SOCKSEnable : 0
}
`
	got := parseScutilProxyOutput(raw)
	if !got.MatchesLocalHTTP(17890) {
		t.Fatalf("expected MatchesLocalHTTP(17890) true, got %+v", got)
	}
	if got.MatchesLocalHTTP(7897) {
		t.Fatalf("expected MatchesLocalHTTP(7897) false")
	}
	if got.ActiveSummary() != "http 127.0.0.1:17890" {
		t.Fatalf("ActiveSummary = %q", got.ActiveSummary())
	}
}

func TestMergeBypassDomains(t *testing.T) {
	existing := parseBypassDomainsOutput("There aren't any bypass domains set on Wi-Fi.\n")
	if len(existing) != 0 {
		t.Fatalf("expected empty existing domains, got %v", existing)
	}
	merged := mergeBypassDomains([]string{"corp.internal", "localhost"}, defaultLocalBypassDomains)
	if len(merged) != len(defaultLocalBypassDomains)+1 {
		t.Fatalf("unexpected merged count: %v", merged)
	}
	if merged[0] != "corp.internal" {
		t.Fatalf("expected existing custom domain preserved first, got %v", merged)
	}
}

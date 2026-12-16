package cmd

import (
	"bytes"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"slices"
	"strings"
	"testing"

	"github.com/tght/lan-proxy-gateway/internal/config"
)

func TestRoutingSetExpectedBaseline(t *testing.T) {
	t.Setenv("XDG_CONFIG_HOME", t.TempDir())
	paths, err := config.ResolvePaths()
	if err != nil {
		t.Fatal(err)
	}
	// A reload must never reach the host's running gateway.
	api := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(http.StatusOK) }))
	defer api.Close()
	cfg := config.Default()
	cfg.Runtime.APIPort = api.Listener.Addr().(*net.TCPAddr).Port
	cfg.Routing.Rules = []config.RoutingRule{{Type: "domain", Value: "base.example", Action: "proxy"}, {Type: "domain", Value: "learned.example", Action: "proxy", Learned: true, Group: "自动学习"}}
	config.Normalize(cfg)
	if err := config.Save(cfg, paths.ConfigFile); err != nil {
		t.Fatal(err)
	}
	original, _ := os.ReadFile(paths.ConfigFile)
	oldRules, oldExpected := routingRulesJSON, routingExpectedJSON
	flag := routingSetCmd.Flags().Lookup("expected-rules-json")
	oldChanged := flag.Changed
	t.Cleanup(func() {
		routingRulesJSON, routingExpectedJSON = oldRules, oldExpected
		flag.Changed = oldChanged
		routingSetCmd.SetOut(nil)
	})
	routingSetCmd.SetOut(io.Discard)
	flag.Changed = true
	desired := slices.Clone(cfg.Routing.Rules)
	desired[0].Action = "direct"
	data, _ := json.Marshal(desired)
	routingRulesJSON = string(data)
	routingExpectedJSON = `[]`
	if err := routingSetCmd.RunE(routingSetCmd, nil); err == nil || !strings.Contains(err.Error(), "未覆盖") {
		t.Fatalf("expected stale baseline rejection: %v", err)
	}
	unchanged, _ := os.ReadFile(paths.ConfigFile)
	if !bytes.Equal(original, unchanged) {
		t.Fatal("stale editor overwrote config")
	}
	data, _ = json.Marshal(cfg.Routing.Rules)
	routingExpectedJSON = string(data)
	if err := routingSetCmd.RunE(routingSetCmd, nil); err != nil {
		t.Fatal(err)
	}
	saved, err := config.LoadFrom(paths.ConfigFile)
	if err != nil {
		t.Fatal(err)
	}
	if !slices.Equal(saved.Routing.Rules, desired) {
		t.Fatal("matching baseline failed to save or lost learned rule")
	}

	// Apply a conditional edit over stdin, then replay the stale request.
	flag.Changed = false
	stdin := routingSetCmd.Flags().Lookup("stdin")
	oldInput, oldStdin := stdin.Value.String(), stdin.Changed
	t.Cleanup(func() {
		stdin.Value.Set(oldInput)
		stdin.Changed = oldStdin
		routingSetCmd.SetIn(nil)
	})
	if err := routingSetCmd.Flags().Set("stdin", "true"); err != nil {
		t.Fatal(err)
	}
	request, err := json.Marshal(routingUpdate{Rules: cfg.Routing.Rules, Expected: desired})
	if err != nil {
		t.Fatal(err)
	}
	routingSetCmd.SetIn(bytes.NewReader(request))
	if err := routingSetCmd.RunE(routingSetCmd, nil); err != nil {
		t.Fatal(err)
	}
	routingSetCmd.SetIn(bytes.NewReader(request))
	if err := routingSetCmd.RunE(routingSetCmd, nil); err == nil || !strings.Contains(err.Error(), "未覆盖") {
		t.Fatalf("stale stdin edit must fail: %v", err)
	}
	saved, err = config.LoadFrom(paths.ConfigFile)
	if err != nil || !slices.Equal(saved.Routing.Rules, cfg.Routing.Rules) {
		t.Fatalf("stdin edit did not preserve original order and learned markers: %v", err)
	}
}

func TestReadRoutingUpdate(t *testing.T) {
	for _, input := range []string{
		`{}`, `{"rules":[]}`, `{"expected":[]}`, `{"expected":[],"rules":null}`,
		`{"expected":[],"rules":[]}{}`, `{"expected":[],"rules":[],"typo":true}`,
	} {
		if _, err := readRoutingUpdate(strings.NewReader(input)); err == nil {
			t.Fatalf("accepted malformed request %s", input)
		}
	}
	request := routingUpdate{Rules: []config.RoutingRule{}, Expected: []config.RoutingRule{}}
	for i := 0; i < 10000; i++ {
		rule := config.RoutingRule{Type: "domain", Value: "example.org", Action: "proxy", Group: "自动学习", Learned: true}
		request.Rules = append(request.Rules, rule)
		request.Expected = append(request.Expected, rule)
	}
	data, err := json.Marshal(request)
	if err != nil {
		t.Fatal(err)
	}
	got, err := readRoutingUpdate(bytes.NewReader(data))
	if err != nil || !slices.Equal(got.Rules, request.Rules) || !slices.Equal(got.Expected, request.Expected) {
		t.Fatalf("large stdin update lost data: %v", err)
	}
}

func TestRoutingSwitchAndCopyCLI(t *testing.T) {
	t.Setenv("XDG_CONFIG_HOME", t.TempDir())
	paths, err := config.ResolvePaths()
	if err != nil {
		t.Fatal(err)
	}
	cfg := config.Default()
	cfg.Egress.Mode = config.EgressProxy
	cfg.Egress.Upstreams = []config.NamedUpstream{
		{Name: "cc", Type: config.ProxyTypeHTTP, Host: "a.example.com", Port: 4443, Via: config.UpstreamViaProxy},
		{Name: "us", Type: config.ProxyTypeSOCKS5, Host: "b.example.com", Port: 1080, Via: config.UpstreamViaProxy},
	}
	cfg.Egress.UpstreamGroups = []config.UpstreamGroup{
		{Name: "ai", Enabled: config.BoolPtr(true), Active: "cc", Members: []string{"cc", "us"}},
	}
	cfg.Routing.Rules = []config.RoutingRule{
		{Type: "domain-suffix", Value: "openai.com", Action: "proxy:cc", Group: "OpenAI"},
	}
	config.Normalize(cfg)
	if err := config.Save(cfg, paths.ConfigFile); err != nil {
		t.Fatal(err)
	}
	oldFrom, oldTo, oldGrp, oldJSON := routingFromAction, routingToAction, routingCopyGroup, routingMigrateJSON
	t.Cleanup(func() {
		routingFromAction, routingToAction, routingCopyGroup, routingMigrateJSON = oldFrom, oldTo, oldGrp, oldJSON
		routingCopyCmd.SetOut(nil)
		routingSwitchCmd.SetOut(nil)
	})

	var buf bytes.Buffer
	routingFromAction, routingToAction, routingCopyGroup, routingMigrateJSON = "proxy:cc", "proxy:us", "", true
	routingCopyCmd.SetOut(&buf)
	if err := routingCopyCmd.RunE(routingCopyCmd, nil); err != nil {
		t.Fatalf("routing copy failed: %v", err)
	}
	if !strings.Contains(buf.String(), `"affected":1`) {
		t.Fatalf("unexpected copy output: %s", buf.String())
	}

	buf.Reset()
	routingFromAction, routingToAction, routingMigrateJSON = "proxy:cc", "proxy:ai", true
	routingSwitchCmd.SetOut(&buf)
	if err := routingSwitchCmd.RunE(routingSwitchCmd, nil); err != nil {
		t.Fatalf("routing switch failed: %v", err)
	}
	if !strings.Contains(buf.String(), `"to":"proxy:ai"`) {
		t.Fatalf("unexpected switch output: %s", buf.String())
	}

	saved, err := config.LoadFrom(paths.ConfigFile)
	if err != nil {
		t.Fatal(err)
	}
	if len(saved.Routing.Rules) != 2 || saved.Routing.Rules[0].Action != "proxy:ai" || saved.Routing.Rules[1].Action != "proxy:us" {
		t.Fatalf("unexpected saved rules: %+v", saved.Routing.Rules)
	}
}

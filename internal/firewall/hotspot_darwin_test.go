//go:build darwin

package firewall

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
)

func TestHotspotPFUsesOwnEarlyAnchorAndNeverEnablesSystemPF(t *testing.T) {
	for _, enabled := range []bool{false, true} {
		var writes int
		var commands []string
		m := &darwinManager{
			write: func(string, []byte) error { writes++; return nil },
			run:   func(args ...string) error { commands = append(commands, strings.Join(args, " ")); return nil },
			output: func(args ...string) (string, error) {
				if strings.Join(args, " ") == "-s nat" {
					return `rdr-anchor "com.apple/*"`, nil
				}
				if enabled {
					return "Status: Enabled", nil
				}
				return "Status: Disabled", nil
			},
		}
		report, err := m.Apply(Config{Hotspot: true, Iface: "bridge100"})
		if !enabled {
			if err == nil || writes != 0 || len(commands) != 0 {
				t.Fatal("disabled sharing PF must remain untouched")
			}
		} else {
			if err != nil {
				t.Fatal(err)
			}
			if report.WeEnabledPF || len(commands) != 2 || !strings.HasPrefix(commands[0], "-a com.apple/000.lan-proxy-gateway -f ") {
				t.Fatalf("unexpected PF mutation: %v %+v", commands, report)
			}
			if commands[1] != "-a com.apple/lan-proxy-gateway -F all" {
				t.Fatal("legacy ingress was not removed")
			}
		}
	}
}

func TestHotspotNativePFSyntax(t *testing.T) {
	if os.Getenv("HOTSPOT_PF_SYNTAX") != "1" {
		t.Skip("opt-in syntax validation on a Mac with Internet Sharing interfaces")
	}
	rules := renderPFAnchor(Config{Hotspot: true, Iface: "bridge100", CaptureInterfaces: []string{"bridge100", "ap1"}, GatewayIP: "192.168.2.1", LANCIDRs: []string{"192.168.2.0/24"}, DNSLocalRedirect: true, DNSHijack: true, DNSPort: 1053, TCPRedirect: true, RedirPort: 17892, UDPFakeIPRedir: true, UDPRedirPort: 17893, FakeIPRange: "198.18.0.0/16", QUICBlock: true, IPv6Block: true})
	p := filepath.Join(t.TempDir(), "hotspot.pf")
	if err := os.WriteFile(p, []byte(rules), 0600); err != nil {
		t.Fatal(err)
	}
	out, err := exec.Command("/sbin/pfctl", "-n", "-f", p).CombinedOutput()
	if err != nil {
		t.Fatalf("pf syntax rejected: %v\n%s\n%s", err, out, rules)
	}
}

func TestLANModeCoCapturesSharingBridgeAlongsidePrimaryAnchor(t *testing.T) {
	written := map[string]string{}
	var commands []string
	m := &darwinManager{
		write: func(path string, data []byte) error { written[path] = string(data); return nil },
		run:   func(args ...string) error { commands = append(commands, strings.Join(args, " ")); return nil },
		output: func(args ...string) (string, error) {
			if strings.Join(args, " ") == "-s nat" {
				return `nat-anchor "com.apple/*"`, nil
			}
			return "Status: Enabled", nil
		},
	}
	cfg := Config{
		Iface:            "en1",
		GatewayIP:        "192.168.12.100",
		RedirPort:        17892,
		UDPRedirPort:     17893,
		FakeIPRange:      "198.18.0.0/16",
		DNSPort:          1053,
		DNSEnabled:       true,
		DNSLocalRedirect: true,
		TCPRedirect:      true,
		UDPFakeIPRedir:   true,
		QUICBlock:        true,
		SharingBridge: &SharingBridge{
			Interface:         "bridge100",
			GatewayIP:         "192.168.2.1",
			CIDR:              "192.168.2.0/24",
			CaptureInterfaces: []string{"bridge100", "en0"},
		},
	}
	if _, err := m.Apply(cfg); err != nil {
		t.Fatal(err)
	}
	if len(commands) != 2 ||
		!strings.HasPrefix(commands[0], "-a com.apple/lan-proxy-gateway -f ") ||
		!strings.HasPrefix(commands[1], "-a com.apple/000.lan-proxy-gateway -f ") {
		t.Fatalf("expected both primary and early sharing anchors loaded, got: %v", commands)
	}
	lanRules := written[pfAnchorFile]
	bridgeRules := written[pfSharingAnchorFile]
	if !strings.Contains(lanRules, "rdr pass on en1 proto tcp from any to ! 192.168.12.100 -> 127.0.0.1 port 17892") {
		t.Fatalf("missing primary LAN TCP redirect:\n%s", lanRules)
	}
	for _, want := range []string{
		"no rdr on { bridge100 en0 } from 192.168.2.1 to any",
		"rdr pass on { bridge100 en0 } proto udp from 192.168.2.0/24 to 192.168.2.1 port 53 -> 192.168.2.1 port 1053",
		"rdr pass on { bridge100 en0 } proto udp from 192.168.2.0/24 to 198.18.0.0/16 -> 127.0.0.1 port 17893",
		"rdr pass on { bridge100 en0 } proto tcp from 192.168.2.0/24 to ! 192.168.2.1 -> 127.0.0.1 port 17892",
		"block return quick on { bridge100 en0 } proto udp from 192.168.2.0/24 to any port 443",
	} {
		if !strings.Contains(bridgeRules, want) {
			t.Fatalf("sharing bridge rules missing %q:\n%s", want, bridgeRules)
		}
	}
	if strings.Contains(bridgeRules, "nat on ") {
		t.Fatalf("sharing bridge must not own NAT:\n%s", bridgeRules)
	}
}

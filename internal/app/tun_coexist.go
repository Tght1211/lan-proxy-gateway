package app

import (
	"context"
	"net/netip"
	"os/exec"
	"runtime"
	"strings"
	"time"

	"github.com/tght/lan-proxy-gateway/internal/dns"
)

// AlternateFakeIPRange is the second /16 inside RFC 2544 (198.18.0.0/15), used
// automatically when a host TUN proxy (e.g. Clash Verge / Mihomo / sing-box)
// already owns routes covering the default 198.18.0.0/16 range.
const AlternateFakeIPRange = "198.19.0.0/16"

// HostTUNStatus reports whether a host-level TUN VPN/proxy was detected on the
// configured fake-IP range and how the gateway adapted to coexist with it.
type HostTUNStatus struct {
	Detected             bool   `json:"detected"`
	Interface            string `json:"interface,omitempty"`
	ConflictingRange     string `json:"conflicting_range,omitempty"`
	EffectiveFakeIPRange string `json:"effective_fake_ip_range,omitempty"`
	AutoShifted          bool   `json:"auto_shifted"`
}

// routeInterfaceProber resolves which OS interface currently routes an IP.
// Replaced in tests.
var routeInterfaceProber = detectRouteInterface

func resolveHostTUNStatus(configuredRange string, probe func(netip.Addr) string) HostTUNStatus {
	configured := strings.TrimSpace(configuredRange)
	if configured == "" {
		configured = dns.DefaultFakeIPRange
	}
	status := HostTUNStatus{
		EffectiveFakeIPRange: configured,
	}
	prefix, err := netip.ParsePrefix(configured)
	if err != nil || probe == nil {
		return status
	}
	sample := prefix.Masked().Addr().Next()
	if !sample.IsValid() || !prefix.Contains(sample) {
		sample = prefix.Addr()
	}
	iface := strings.TrimSpace(probe(sample))
	if !isTUNInterface(iface) {
		return status
	}
	status.Detected = true
	status.Interface = iface
	status.ConflictingRange = configured
	if configured == dns.DefaultFakeIPRange {
		status.EffectiveFakeIPRange = AlternateFakeIPRange
		status.AutoShifted = true
	}
	return status
}

func isTUNInterface(name string) bool {
	lower := strings.ToLower(strings.TrimSpace(name))
	if lower == "" {
		return false
	}
	for _, prefix := range []string{"utun", "tun", "tap", "mihomo", "clash", "sing", "meta"} {
		if strings.HasPrefix(lower, prefix) {
			return true
		}
	}
	return false
}

func detectRouteInterface(ip netip.Addr) string {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "darwin":
		cmd = exec.CommandContext(ctx, "route", "-n", "get", ip.String())
	case "linux":
		cmd = exec.CommandContext(ctx, "ip", "route", "get", ip.String())
	default:
		return ""
	}
	out, err := cmd.Output()
	if err != nil {
		return ""
	}
	return parseRouteInterface(string(out))
}

func parseRouteInterface(output string) string {
	for _, line := range strings.Split(output, "\n") {
		trimmed := strings.TrimSpace(line)
		// macOS `route -n get`: "interface: utun4"
		if strings.HasPrefix(trimmed, "interface:") {
			return strings.TrimSpace(strings.TrimPrefix(trimmed, "interface:"))
		}
		// Linux `ip route get`: "198.18.0.1 dev Meta src 198.18.0.1 uid 0"
		fields := strings.Fields(trimmed)
		for i := 0; i+1 < len(fields); i++ {
			if fields[i] == "dev" {
				return fields[i+1]
			}
		}
	}
	return ""
}

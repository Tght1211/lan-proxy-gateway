package app

import (
	"io"
	"log/slog"
	"net/netip"
	"testing"

	"github.com/tght/lan-proxy-gateway/internal/config"
)

func TestParseRouteInterface(t *testing.T) {
	macOut := `   route to: 198.18.0.1
destination: 198.18.0.0
       mask: 255.255.192.0
  interface: utun4
      flags: <UP,DONE,STATIC>
`
	if got := parseRouteInterface(macOut); got != "utun4" {
		t.Fatalf("mac parse = %q, want utun4", got)
	}

	linuxOut := "198.18.0.1 dev Meta src 198.18.0.1 uid 0\n    cache\n"
	if got := parseRouteInterface(linuxOut); got != "Meta" {
		t.Fatalf("linux parse = %q, want Meta", got)
	}

	normalOut := "  interface: en1\n"
	if got := parseRouteInterface(normalOut); got != "en1" {
		t.Fatalf("normal parse = %q, want en1", got)
	}
}

func TestResolveHostTUNStatus(t *testing.T) {
	// No TUN: keep configured default range.
	st := resolveHostTUNStatus("198.18.0.0/16", func(netip.Addr) string { return "en1" })
	if st.Detected || st.AutoShifted || st.EffectiveFakeIPRange != "198.18.0.0/16" {
		t.Fatalf("unexpected normal status: %+v", st)
	}

	// Host TUN detected on default range: auto-shift to 198.19.0.0/16.
	st = resolveHostTUNStatus("198.18.0.0/16", func(netip.Addr) string { return "utun4" })
	if !st.Detected || !st.AutoShifted || st.Interface != "utun4" || st.EffectiveFakeIPRange != AlternateFakeIPRange {
		t.Fatalf("expected auto-shift on utun4, got %+v", st)
	}

	// Host TUN detected on custom user range: report detected, preserve user's custom range.
	st = resolveHostTUNStatus("198.19.0.0/16", func(netip.Addr) string { return "utun4" })
	if !st.Detected || st.AutoShifted || st.EffectiveFakeIPRange != "198.19.0.0/16" {
		t.Fatalf("expected preserved custom range, got %+v", st)
	}
}

func TestRefreshHostTUNMidSession(t *testing.T) {
	origProber := routeInterfaceProber
	t.Cleanup(func() { routeInterfaceProber = origProber })

	cfg := config.Default()
	rt := &daemonRuntime{
		logger:         slog.New(slog.NewTextHandler(io.Discard, nil)),
		effectiveRange: cfg.Runtime.FakeIPRange,
	}

	// Starts with no TUN.
	routeInterfaceProber = func(netip.Addr) string { return "en1" }
	rt.refreshHostTUN(cfg)
	if rt.isForeignTUNFakeIP(netip.MustParseAddr("198.18.18.146")) {
		t.Fatal("should not treat 198.18.18.146 as foreign TUN when no TUN is active")
	}

	// User enables Clash Verge TUN mid-session.
	routeInterfaceProber = func(netip.Addr) string { return "utun4" }
	rt.refreshHostTUN(cfg)
	st := rt.hostTUNStatus()
	if !st.Detected || st.Interface != "utun4" || st.AutoShifted {
		t.Fatalf("unexpected mid-session status: %+v", st)
	}
	if !rt.isForeignTUNFakeIP(netip.MustParseAddr("198.18.18.146")) {
		t.Fatal("expected foreign TUN passthrough to activate when TUN turns on mid-session")
	}
}

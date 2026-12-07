// Package gateway owns the main feature: turning this host into a LAN gateway.
//
// It orchestrates IP forwarding (via internal/platform) and the firewall rule
// set (via internal/firewall) behind a small high-level API, and persists a
// runtime state file so a later `gateway stop` process only rolls back what
// we actually changed (issue #5 lesson: never slam ip_forward back to 0 if
// the user had it on before us).
package gateway

import (
	"fmt"
	"sync"

	"github.com/tght/lan-proxy-gateway/internal/hotspot"

	"github.com/tght/lan-proxy-gateway/internal/firewall"
	"github.com/tght/lan-proxy-gateway/internal/platform"
)

// Gateway represents the LAN-gateway subsystem.
type Gateway struct {
	mu                  sync.Mutex
	hotspotStatus       hotspot.Status
	detectHotspot       func() hotspot.Status
	sharingBridgeStatus hotspot.Status
	detectSharingBridge func() hotspot.Status
	stopped             bool

	plat      platform.Platform
	fw        firewall.Manager
	info      platform.NetworkInfo
	statePath string // 可选；空字符串表示不写状态文件（测试）
}

// New creates a Gateway bound to the current platform and firewall backend.
func New() *Gateway {
	return &Gateway{plat: platform.Current(), fw: firewall.New()}
}

// newForTest injects fakes.
func newForTest(plat platform.Platform, fw firewall.Manager) *Gateway {
	return &Gateway{
		plat:                plat,
		fw:                  fw,
		detectHotspot:       func() hotspot.Status { return hotspot.Status{} },
		detectSharingBridge: func() hotspot.Status { return hotspot.Status{} },
	}
}

// SetStatePath 让 app 层把 runtime.state 的位置交给 gateway。
// 状态文件用来记录我们这次 Enable() 改了什么，stop 时只回滚自己改过的部分。
func (g *Gateway) SetStatePath(path string) {
	g.statePath = path
}

// Info returns cached network info; populated by Detect().
func (g *Gateway) Info() platform.NetworkInfo { g.mu.Lock(); defer g.mu.Unlock(); return g.info }

func (g *Gateway) HotspotStatus() hotspot.Status {
	g.mu.Lock()
	defer g.mu.Unlock()
	return g.hotspotStatus
}

// SharingBridgeStatus returns the last observed coexisting macOS Internet
// Sharing bridge status (e.g. Wi-Fi shared to wired Ethernet via bridge100).
func (g *Gateway) SharingBridgeStatus() hotspot.Status {
	g.mu.Lock()
	defer g.mu.Unlock()
	return g.sharingBridgeStatus
}

// Detect populates the network info (default interface, IP, router gateway).
func (g *Gateway) Detect() error { g.mu.Lock(); defer g.mu.Unlock(); return g.detect() }

func (g *Gateway) detect() error {
	info, err := g.plat.DetectNetwork()
	if err != nil {
		return err
	}
	g.info = info
	return nil
}

// Enable turns on IP forwarding and applies the firewall rule set
// (idempotent full-sync; safe to re-run for live reconfiguration).
func (g *Gateway) Enable(fwCfg firewall.Config) error {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.stopped {
		return fmt.Errorf("网关已停止，请重新启动核心")
	}
	if fwCfg.Hotspot {
		return g.enableHotspot(fwCfg)
	}

	if fwCfg.Iface == "" || fwCfg.GatewayIP == "" {
		if err := g.detect(); err != nil && g.info.Interface == "" {
			return fmt.Errorf("detect network: %w", err)
		}
	}
	if fwCfg.Iface == "" {
		fwCfg.Iface = g.info.Interface
	}
	if fwCfg.GatewayIP == "" {
		fwCfg.GatewayIP = g.info.IP
	}
	// Automatically co-capture any active macOS Internet Sharing bridge (e.g.
	// Wi-Fi shared to wired Ethernet en0 via bridge100) alongside the primary LAN
	// interface so wired-shared consoles receive full transparent gateway proxy.
	sb := g.discoverSharingBridge()
	g.sharingBridgeStatus = sb
	if fwCfg.SharingBridge == nil && sb.Available && sb.Interface != "" && sb.Interface != fwCfg.Iface && sb.IP != "" && sb.CIDR != "" {
		fwCfg.SharingBridge = &firewall.SharingBridge{
			Interface:         sb.Interface,
			GatewayIP:         sb.IP,
			CIDR:              sb.CIDR,
			CaptureInterfaces: append([]string{sb.Interface}, sb.Members...),
		}
		g.sharingBridgeStatus.Applied = true
	}
	priorForward, _ := g.plat.IPForwardEnabled()
	existing, _ := readRuntimeState(g.statePath)

	if err := g.plat.EnableIPForward(); err != nil {
		return fmt.Errorf("enable IP forwarding: %w", err)
	}

	report, err := g.fw.Apply(fwCfg)
	if err != nil {
		g.sharingBridgeStatus.Applied = false
		return fmt.Errorf("apply firewall rules: %w", err)
	}

	state := runtimeState{
		Iface:               g.info.Interface,
		WeEnabledIPForward:  existing.WeEnabledIPForward || !priorForward,
		WeEnabledPF:         existing.WeEnabledPF || report.WeEnabledPF,
		WeDisabledHWCKSumRX: existing.WeDisabledHWCKSumRX || report.WeDisabledHWCKSumRX,
		PreserveGlobals:     existing.PreserveGlobals || sb.Available,
		FirewallApplied:     true,
	}
	_ = writeRuntimeState(g.statePath, state)
	return nil
}

// Disable is the inverse of Enable, best-effort: remove our firewall rules,
// restore ip_forward only if we flipped it, disable pf only if we enabled it.
func (g *Gateway) Disable() error {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.stopped = true
	g.hotspotStatus.Applied = false
	g.sharingBridgeStatus.Applied = false

	state, _ := readRuntimeState(g.statePath)

	var fwErr error
	if state.FirewallApplied || state.Iface != "" {
		fwErr = g.fw.Remove()
	}

	var disableErr error
	// Internet Sharing may have started since our legacy LAN mode. Its globals
	// must remain enabled even if this process originally enabled them.
	preserve := state.PreserveGlobals || ((state.WeEnabledIPForward || state.WeEnabledPF) && (g.discoverHotspot().Available || g.discoverSharingBridge().Available))
	if state.WeEnabledIPForward && !preserve {
		disableErr = g.plat.DisableIPForward()
	}
	if state.WeEnabledPF && !preserve {
		_ = firewall.DisablePF()
	}
	if state.WeDisabledHWCKSumRX {
		_ = firewall.RestoreHWCKSumRX()
	}
	_ = removeRuntimeState(g.statePath)
	if fwErr != nil {
		return fwErr
	}
	return disableErr
}

// Status reports whether IP forwarding is currently active.
type Status struct {
	IPForward bool
	Interface string
	LocalIP   string
	Router    string
}

// Status returns the live status.
func (g *Gateway) Status() (Status, error) {
	g.mu.Lock()
	defer g.mu.Unlock()
	if g.info.Interface == "" {
		_ = g.detect()
	}
	on, err := g.plat.IPForwardEnabled()
	if err != nil {
		return Status{}, err
	}
	return Status{
		IPForward: on,
		Interface: g.info.Interface,
		LocalIP:   g.info.IP,
		Router:    g.info.Gateway,
	}, nil
}

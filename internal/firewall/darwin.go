//go:build darwin

package firewall

import (
	"fmt"
	"os"
	"os/exec"
	"strings"
)

const (
	pfAnchorName        = "com.apple/lan-proxy-gateway"
	pfHotspotAnchor     = "com.apple/000.lan-proxy-gateway"
	pfAnchorFile        = "/etc/pf.anchors/lan-proxy-gateway"
	pfSharingAnchorFile = "/etc/pf.anchors/lan-proxy-gateway-sharing"
	hwcksumRXSysctl     = "net.link.generic.system.hwcksum_rx"
)

type darwinManager struct {
	// seams for tests
	run    func(args ...string) error
	output func(args ...string) (string, error)
	write  func(path string, data []byte) error
	sysctl func(args ...string) (string, error)
}

func newPlatformManager() Manager {
	return &darwinManager{
		run: func(args ...string) error {
			out, err := exec.Command("pfctl", args...).CombinedOutput()
			if err != nil {
				return fmt.Errorf("pfctl %s: %v: %s", strings.Join(args, " "), err, out)
			}
			return nil
		},
		output: func(args ...string) (string, error) {
			out, err := exec.Command("pfctl", args...).CombinedOutput()
			return string(out), err
		},
		write: func(path string, data []byte) error {
			return os.WriteFile(path, data, 0o600)
		},
		sysctl: func(args ...string) (string, error) {
			out, err := exec.Command("sysctl", args...).CombinedOutput()
			return string(out), err
		},
	}
}

func (m *darwinManager) Apply(c Config) (Report, error) {
	anchor := pfAnchorName
	if c.Hotspot {
		anchor = pfHotspotAnchor
		enabled, err := m.pfEnabled()
		if err != nil {
			return Report{}, err
		}
		if !enabled {
			return Report{}, fmt.Errorf("系统互联网共享尚未启用防火墙，请重新开启共享后重试")
		}
	}

	if err := m.write(pfAnchorFile, []byte(renderPFAnchor(c))); err != nil {
		return Report{}, fmt.Errorf("写入 pf anchor 失败: %w", err)
	}
	if err := m.run("-a", anchor, "-f", pfAnchorFile); err != nil {
		return Report{}, err
	}
	// When running in LAN mode alongside macOS Internet Sharing (e.g. Wi-Fi
	// shared to wired Ethernet via bridge100/en0), co-load the sharing bridge
	// into the early 000.* anchor (before Apple's sharing NAT) without flushing
	// the primary LAN anchor. Otherwise keep exactly one ingress mode.
	if !c.Hotspot && c.SharingBridge != nil && c.SharingBridge.Interface != "" {
		bridgeRules := renderPFAnchor(sharingBridgePFConfig(c))
		if err := m.write(pfSharingAnchorFile, []byte(bridgeRules)); err != nil {
			return Report{}, fmt.Errorf("写入共享网桥 pf anchor 失败: %w", err)
		}
		if err := m.run("-a", pfHotspotAnchor, "-f", pfSharingAnchorFile); err != nil {
			return Report{}, err
		}
	} else {
		other := pfHotspotAnchor
		if c.Hotspot {
			other = pfAnchorName
		}
		if err := m.run("-a", other, "-F", "all"); err != nil {
			return Report{}, err
		}
		if !c.Hotspot {
			_ = os.Remove(pfSharingAnchorFile)
		}
	}

	// Stock macOS pf.conf references the com.apple/* wildcard anchors; a custom
	// pf.conf without them would load our rules but never execute them. Detect
	// that and tell the user exactly what to add instead of editing their file.
	nat, err := m.output("-s", "nat")
	if err != nil || !strings.Contains(nat, "com.apple") {
		return Report{}, fmt.Errorf("pf 主规则集缺少 com.apple/* 通配 anchor，请在 /etc/pf.conf 的对应位置加入：\n" +
			"  nat-anchor \"com.apple/*\"\n  rdr-anchor \"com.apple/*\"\n  anchor \"com.apple/*\"\n然后执行 sudo pfctl -f /etc/pf.conf")
	}
	enabled, err := m.pfEnabled()
	if err != nil {
		return Report{}, err
	}
	var rep Report
	if !enabled && !c.Hotspot {
		if err := m.run("-e"); err != nil {
			return Report{}, err
		}
		rep.WeEnabledPF = true
	}
	// On Apple Silicon Wi-Fi/NICs with PARTIAL_CSUM hardware RX checksum
	// offloading, XNU's TCP stack discards PF-redirected inbound SYN packets
	// with bad checksums (leaving states stuck in CLOSED:SYN_SENT). Disable
	// hwcksum_rx while transparent TCP redirection is active, and restore it
	// on Disable if we changed it.
	if c.TCPRedirect && m.sysctl != nil {
		if val, err := m.sysctl("-n", hwcksumRXSysctl); err == nil && strings.TrimSpace(val) == "1" {
			if _, err := m.sysctl("-w", hwcksumRXSysctl+"=0"); err == nil {
				rep.WeDisabledHWCKSumRX = true
			}
		}
	}
	return rep, nil
}

func (m *darwinManager) Remove() error {
	// flush our anchor; disabling pf itself is the caller's decision (only
	// when WeEnabledPF was recorded)
	for _, anchor := range []string{pfAnchorName, pfHotspotAnchor} {
		if err := m.run("-a", anchor, "-F", "all"); err != nil {
			return err
		}
	}
	_ = os.Remove(pfAnchorFile)
	_ = os.Remove(pfSharingAnchorFile)
	return nil
}

func (m *darwinManager) pfEnabled() (bool, error) {
	out, err := m.output("-s", "info")
	if err != nil {
		return false, fmt.Errorf("查询 pf 状态失败: %v: %s", err, out)
	}
	for line := range strings.Lines(out) {
		if strings.HasPrefix(line, "Status:") {
			return strings.Contains(line, "Enabled"), nil
		}
	}
	return false, fmt.Errorf("无法解析 pf 状态: %s", out)
}

// DisablePF turns pf off — only call when Report.WeEnabledPF was recorded.
func DisablePF() error {
	out, err := exec.Command("pfctl", "-d").CombinedOutput()
	if err != nil {
		return fmt.Errorf("pfctl -d: %v: %s", err, out)
	}
	return nil
}

// RestoreHWCKSumRX re-enables hardware RX checksum offloading — only call when
// Report.WeDisabledHWCKSumRX was recorded.
func RestoreHWCKSumRX() error {
	out, err := exec.Command("sysctl", "-w", hwcksumRXSysctl+"=1").CombinedOutput()
	if err != nil {
		return fmt.Errorf("sysctl -w %s=1: %v: %s", hwcksumRXSysctl, err, out)
	}
	return nil
}

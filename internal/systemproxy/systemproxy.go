package systemproxy

import (
	"errors"
	"fmt"
	"strconv"
	"strings"
)

var ErrNotSupported = errors.New("当前系统不支持自动配置系统代理")

type Mode string

const (
	ModeHTTP   Mode = "http"
	ModeSOCKS5 Mode = "socks5"
)

type Service struct {
	Name    string `json:"name"`
	Mode    Mode   `json:"mode,omitempty"`
	Enabled bool   `json:"enabled"`
	Host    string `json:"host,omitempty"`
	Port    int    `json:"port,omitempty"`
}

type Status struct {
	Services []Service `json:"services"`
}

// EffectiveStatus represents the active system-wide proxy configuration
// reported by macOS SystemConfiguration (`scutil --proxy`).
type EffectiveStatus struct {
	HTTPEnabled  bool   `json:"http_enabled"`
	HTTPHost     string `json:"http_host,omitempty"`
	HTTPPort     int    `json:"http_port,omitempty"`
	HTTPSEnabled bool   `json:"https_enabled"`
	HTTPSHost    string `json:"https_host,omitempty"`
	HTTPSPort    int    `json:"https_port,omitempty"`
	SOCKSEnabled bool   `json:"socks_enabled"`
	SOCKSHost    string `json:"socks_host,omitempty"`
	SOCKSPort    int    `json:"socks_port,omitempty"`
}

var defaultLocalBypassDomains = []string{
	"127.0.0.1",
	"localhost",
	"::1",
	"*.local",
	"192.168.0.0/16",
	"10.0.0.0/8",
	"172.16.0.0/12",
	"<local>",
}

func (e EffectiveStatus) MatchesLocalHTTP(port int) bool {
	return port > 0 && e.HTTPEnabled && isLoopbackHost(e.HTTPHost) && e.HTTPPort == port
}

func (e EffectiveStatus) AnyEnabled() bool {
	return e.HTTPEnabled || e.HTTPSEnabled || e.SOCKSEnabled
}

func (e EffectiveStatus) ActiveSummary() string {
	if e.HTTPEnabled && e.HTTPHost != "" && e.HTTPPort > 0 {
		return fmt.Sprintf("http %s:%d", e.HTTPHost, e.HTTPPort)
	}
	if e.HTTPSEnabled && e.HTTPSHost != "" && e.HTTPSPort > 0 {
		return fmt.Sprintf("https %s:%d", e.HTTPSHost, e.HTTPSPort)
	}
	if e.SOCKSEnabled && e.SOCKSHost != "" && e.SOCKSPort > 0 {
		return fmt.Sprintf("socks5 %s:%d", e.SOCKSHost, e.SOCKSPort)
	}
	return ""
}

func (s Status) Summary() string {
	for _, service := range s.Services {
		if service.Enabled {
			return fmt.Sprintf("%s %s:%d", service.Mode, service.Host, service.Port)
		}
	}
	return "关闭"
}

func Enable(mode Mode, host string, port int) error {
	host = strings.TrimSpace(host)
	if mode != ModeHTTP && mode != ModeSOCKS5 {
		return fmt.Errorf("代理类型必须是 http 或 socks5")
	}
	if host == "" || port < 1 || port > 65535 {
		return fmt.Errorf("代理地址或端口无效")
	}
	return enable(mode, host, port)
}

// EnableLocalHTTP points macOS HTTP/HTTPS system proxy at a local unauthenticated
// proxy listener, disables SOCKS proxy, and ensures loopback/LAN bypass domains.
func EnableLocalHTTP(host string, port int) error {
	host = strings.TrimSpace(host)
	if host == "" || port < 1 || port > 65535 {
		return fmt.Errorf("代理地址或端口无效")
	}
	return enableLocalHTTP(host, port)
}

// DisableMatching disables HTTP/HTTPS system proxy only on network services
// currently pointing at host:port (or any loopback host when host is loopback).
func DisableMatching(host string, port int) (bool, error) {
	host = strings.TrimSpace(host)
	if host == "" || port < 1 || port > 65535 {
		return false, nil
	}
	return disableMatching(host, port)
}

func Disable() error { return disable() }

func Get() (Status, error) { return get() }

func Effective() (EffectiveStatus, error) { return effective() }

func isLoopbackHost(host string) bool {
	switch strings.ToLower(strings.TrimSpace(host)) {
	case "127.0.0.1", "localhost", "::1":
		return true
	default:
		return false
	}
}

func hostMatches(actual, expected string) bool {
	if isLoopbackHost(expected) {
		return isLoopbackHost(actual)
	}
	return strings.EqualFold(strings.TrimSpace(actual), strings.TrimSpace(expected))
}

func parseScutilProxyOutput(output string) EffectiveStatus {
	var st EffectiveStatus
	for _, line := range strings.Split(output, "\n") {
		key, value, ok := strings.Cut(line, ":")
		if !ok {
			continue
		}
		k := strings.TrimSpace(key)
		v := strings.TrimSpace(value)
		switch k {
		case "HTTPEnable":
			st.HTTPEnabled = v == "1"
		case "HTTPProxy":
			st.HTTPHost = v
		case "HTTPPort":
			st.HTTPPort, _ = strconv.Atoi(v)
		case "HTTPSEnable":
			st.HTTPSEnabled = v == "1"
		case "HTTPSProxy":
			st.HTTPSHost = v
		case "HTTPSPort":
			st.HTTPSPort, _ = strconv.Atoi(v)
		case "SOCKSEnable":
			st.SOCKSEnabled = v == "1"
		case "SOCKSProxy":
			st.SOCKSHost = v
		case "SOCKSPort":
			st.SOCKSPort, _ = strconv.Atoi(v)
		}
	}
	return st
}

func parseBypassDomainsOutput(output string) []string {
	var domains []string
	for _, line := range strings.Split(output, "\n") {
		line = strings.TrimSpace(line)
		if line == "" || strings.HasPrefix(line, "There aren't any bypass domains") {
			continue
		}
		domains = append(domains, line)
	}
	return domains
}

func mergeBypassDomains(existing, required []string) []string {
	seen := make(map[string]struct{}, len(existing)+len(required))
	out := make([]string, 0, len(existing)+len(required))
	for _, item := range existing {
		item = strings.TrimSpace(item)
		if item == "" {
			continue
		}
		key := strings.ToLower(item)
		if _, ok := seen[key]; ok {
			continue
		}
		seen[key] = struct{}{}
		out = append(out, item)
	}
	for _, item := range required {
		item = strings.TrimSpace(item)
		if item == "" {
			continue
		}
		key := strings.ToLower(item)
		if _, ok := seen[key]; ok {
			continue
		}
		seen[key] = struct{}{}
		out = append(out, item)
	}
	return out
}

func parseProxyOutput(output string) Service {
	var proxy Service
	for _, line := range strings.Split(output, "\n") {
		key, value, ok := strings.Cut(line, ":")
		if !ok {
			continue
		}
		switch strings.TrimSpace(key) {
		case "Enabled":
			proxy.Enabled = strings.EqualFold(strings.TrimSpace(value), "Yes")
		case "Server":
			proxy.Host = strings.TrimSpace(value)
		case "Port":
			proxy.Port, _ = strconv.Atoi(strings.TrimSpace(value))
		}
	}
	return proxy
}

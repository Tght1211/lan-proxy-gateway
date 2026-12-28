package httpproxy

import (
	"net"
	"net/http"
	"net/netip"
	"strconv"
	"strings"
	"unicode"
	"unicode/utf8"

	"gopkg.in/yaml.v3"
)

type clashSubscriptionConfig struct {
	MixedPort   int               `yaml:"mixed-port"`
	AllowLAN    bool              `yaml:"allow-lan"`
	Mode        string            `yaml:"mode"`
	LogLevel    string            `yaml:"log-level"`
	IPv6        bool              `yaml:"ipv6"`
	Proxies     []clashHTTPProxy  `yaml:"proxies"`
	ProxyGroups []clashProxyGroup `yaml:"proxy-groups"`
	Rules       []string          `yaml:"rules"`
}

type clashHTTPProxy struct {
	Name     string `yaml:"name"`
	Type     string `yaml:"type"`
	Server   string `yaml:"server"`
	Port     int    `yaml:"port"`
	Username string `yaml:"username,omitempty"`
	Password string `yaml:"password,omitempty"`
}

type clashProxyGroup struct {
	Name    string   `yaml:"name"`
	Type    string   `yaml:"type"`
	Proxies []string `yaml:"proxies"`
}

func parseRequestHostPort(rawHost string) (host, port string, portNum int, ok bool) {
	host, port, err := net.SplitHostPort(rawHost)
	if err != nil {
		host = rawHost
		port = "80"
	}
	n, e := strconv.Atoi(port)
	valid := host != "" && e == nil && n > 0 && n < 65536
	if net.ParseIP(host) == nil {
		for _, c := range host {
			if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '.' || c == '-') {
				valid = false
			}
		}
	}
	if !valid {
		return "", "", 0, false
	}
	return host, port, n, true
}

func isLoopbackHost(host string) bool {
	if strings.EqualFold(host, "localhost") {
		return true
	}
	ip, err := netip.ParseAddr(host)
	return err == nil && ip.Unmap().IsLoopback()
}

const defaultClashProxyName = "lan-proxy-gateway"

func isClashSubscriptionDownload(r *http.Request) bool {
	return r.Method != http.MethodConnect && !r.URL.IsAbs() && r.URL.Host == "" && strings.EqualFold(r.URL.Path, "/clash.yaml")
}

// serveClashSubscription serves a Clash/Mihomo-compatible YAML profile on the
// same HTTP proxy listener so clients like Clash Verge can import this gateway
// as a subscription URL. Credentials are never included unless the caller
// authenticates with valid HTTP Basic Auth.
func (s *Server) serveClashSubscription(w http.ResponseWriter, r *http.Request, src string) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		w.Header().Set("Allow", "GET, HEAD")
		http.Error(w, "Method not allowed", http.StatusMethodNotAllowed)
		return
	}
	host, _, portNum, ok := parseRequestHostPort(r.Host)
	if !ok {
		http.Error(w, "Invalid proxy address", http.StatusBadRequest)
		return
	}

	mode := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("mode")))
	if mode == "" {
		mode = "rule"
	}
	if mode != "rule" && mode != "gateway" {
		http.Error(w, "Invalid mode (expected rule or gateway)", http.StatusBadRequest)
		return
	}

	loopbackHost := isLoopbackHost(host)
	proxyName := strings.TrimSpace(r.URL.Query().Get("name"))
	if proxyName == "" {
		proxyName = defaultClashProxyName
	} else {
		if utf8.RuneCountInString(proxyName) > 64 {
			http.Error(w, "Proxy name too long", http.StatusBadRequest)
			return
		}
		for _, ch := range proxyName {
			if unicode.IsControl(ch) {
				http.Error(w, "Invalid proxy name", http.StatusBadRequest)
				return
			}
		}
	}

	c := s.auth.Load()
	authEnabled := c.username != ""
	peer, _ := netip.ParseAddr(src)
	peerUnmapped := peer.Unmap()
	_, peerBypass := c.bypass[peerUnmapped]

	embedCredentials := false
	if authEnabled {
		authHeader := r.Header.Get("Authorization")
		if authHeader != "" {
			if !validBasicAuth(authHeader, c.username, c.password) {
				w.Header().Set("WWW-Authenticate", `Basic realm="LAN Proxy Gateway", charset="UTF-8"`)
				http.Error(w, "Authentication required", http.StatusUnauthorized)
				return
			}
			embedCredentials = true
		} else {
			// Allow unauthenticated subscription download only when the peer is
			// explicitly bypassed AND either:
			//  - the requested Host is loopback (returns 127.0.0.1/localhost with no credentials), OR
			//  - the peer itself is a non-loopback LAN device (cannot be a local TCP tunnel like frpc).
			// Unauthenticated responses never embed credentials.
			if !(peerBypass && (loopbackHost || !peerUnmapped.IsLoopback())) {
				w.Header().Set("WWW-Authenticate", `Basic realm="LAN Proxy Gateway", charset="UTF-8"`)
				http.Error(w, "Authentication required", http.StatusUnauthorized)
				return
			}
		}
	}

	proxy := clashHTTPProxy{
		Name:   proxyName,
		Type:   "http",
		Server: host,
		Port:   portNum,
	}
	if embedCredentials {
		proxy.Username = c.username
		proxy.Password = c.password
	}

	rules := []string{
		"DOMAIN-SUFFIX,local,DIRECT",
		"IP-CIDR,127.0.0.0/8,DIRECT,no-resolve",
		"IP-CIDR,10.0.0.0/8,DIRECT,no-resolve",
		"IP-CIDR,172.16.0.0/12,DIRECT,no-resolve",
		"IP-CIDR,192.168.0.0/16,DIRECT,no-resolve",
		"IP-CIDR6,::1/128,DIRECT,no-resolve",
		"IP-CIDR6,fc00::/7,DIRECT,no-resolve",
		"IP-CIDR6,fe80::/10,DIRECT,no-resolve",
	}
	if mode == "rule" {
		rules = append(rules, "GEOIP,CN,DIRECT")
	}
	rules = append(rules, "MATCH,Proxy")

	doc := clashSubscriptionConfig{
		MixedPort: 7897,
		AllowLAN:  false,
		Mode:      "rule",
		LogLevel:  "info",
		IPv6:      true,
		Proxies:   []clashHTTPProxy{proxy},
		ProxyGroups: []clashProxyGroup{
			{
				Name:    "Proxy",
				Type:    "select",
				Proxies: []string{proxyName, "DIRECT"},
			},
		},
		Rules: rules,
	}

	body, err := yaml.Marshal(&doc)
	if err != nil {
		http.Error(w, "Failed to render subscription", http.StatusInternalServerError)
		return
	}

	w.Header().Set("Content-Type", "text/yaml; charset=utf-8")
	w.Header().Set("Content-Disposition", `inline; filename="lan-proxy-gateway.yaml"`)
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Content-Length", strconv.Itoa(len(body)))
	if r.Method == http.MethodGet {
		_, _ = w.Write(body)
	}
}

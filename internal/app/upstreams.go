package app

import (
	"context"
	"fmt"
	"net"
	"strconv"
	"strings"
	"time"

	"github.com/tght/lan-proxy-gateway/internal/config"
	"github.com/tght/lan-proxy-gateway/internal/relay"
)

// UpstreamStatus is the redacted view of a NamedUpstream exposed in status JSON.
type UpstreamStatus struct {
	Name           string `json:"name"`
	Type           string `json:"type"`
	Host           string `json:"host"`
	Port           int    `json:"port"`
	Username       string `json:"username,omitempty"`
	PasswordSet    bool   `json:"password_set"`
	TLS            bool   `json:"tls,omitempty"`
	SkipCertVerify bool   `json:"skip_cert_verify,omitempty"`
	Via            string `json:"via"`
}

// UpstreamInput carries a create/update/test payload from CLI or native UI.
// When KeepPassword is true and Password is empty, the existing saved password
// for the same upstream name is preserved.
type UpstreamInput struct {
	Name           string `json:"name"`
	Type           string `json:"type"`
	Host           string `json:"host"`
	Port           int    `json:"port"`
	Username       string `json:"username,omitempty"`
	Password       string `json:"password,omitempty"`
	KeepPassword   bool   `json:"keep_password,omitempty"`
	TLS            bool   `json:"tls,omitempty"`
	SkipCertVerify bool   `json:"skip_cert_verify,omitempty"`
	Via            string `json:"via,omitempty"`
}

// UpstreamTestResult reports latency and observed public exit identity for a
// candidate secondary or chained proxy upstream.
type UpstreamTestResult struct {
	OK             bool            `json:"ok"`
	Name           string          `json:"name"`
	Via            string          `json:"via"`
	LatencyMS      int64           `json:"latency_ms,omitempty"`
	EgressIdentity *EgressIdentity `json:"egress_identity,omitempty"`
	Error          string          `json:"error,omitempty"`
}

func (a *App) UpstreamStatuses() []UpstreamStatus {
	upstreams := a.getCfg().Egress.Upstreams
	if len(upstreams) == 0 {
		return nil
	}
	out := make([]UpstreamStatus, 0, len(upstreams))
	for _, u := range upstreams {
		out = append(out, UpstreamStatus{
			Name:           u.Name,
			Type:           u.Type,
			Host:           u.Host,
			Port:           u.Port,
			Username:       u.Username,
			PasswordSet:    u.Password != "",
			TLS:            u.TLS,
			SkipCertVerify: u.SkipCertVerify,
			Via:            u.Via,
		})
	}
	return out
}

// SetUpstreams replaces egress.upstreams atomically, preserving secrets when
// KeepPassword is set, and notifies a running daemon to hot-apply.
func (a *App) SetUpstreams(inputs []UpstreamInput) error {
	_, err := a.updateConfig(func(next *config.Config) (bool, error) {
		existing := make(map[string]config.NamedUpstream, len(next.Egress.Upstreams))
		for _, u := range next.Egress.Upstreams {
			existing[strings.ToLower(strings.TrimSpace(u.Name))] = u
		}
		resolved := make([]config.NamedUpstream, 0, len(inputs))
		for _, in := range inputs {
			u := resolveUpstreamInput(in, existing)
			resolved = append(resolved, u)
		}
		next.Egress.Upstreams = resolved
		return true, nil
	})
	if err != nil {
		return err
	}
	a.pokeReload()
	return nil
}

// UpsertUpstream adds a new named upstream or updates an existing one by name.
func (a *App) UpsertUpstream(in UpstreamInput) error {
	_, err := a.updateConfig(func(next *config.Config) (bool, error) {
		existing := make(map[string]config.NamedUpstream, len(next.Egress.Upstreams))
		for _, u := range next.Egress.Upstreams {
			existing[strings.ToLower(strings.TrimSpace(u.Name))] = u
		}
		resolved := resolveUpstreamInput(in, existing)
		replaced := false
		for i := range next.Egress.Upstreams {
			if strings.EqualFold(next.Egress.Upstreams[i].Name, resolved.Name) {
				next.Egress.Upstreams[i] = resolved
				replaced = true
				break
			}
		}
		if !replaced {
			next.Egress.Upstreams = append(next.Egress.Upstreams, resolved)
		}
		return true, nil
	})
	if err != nil {
		return err
	}
	a.pokeReload()
	return nil
}

// RemoveUpstream deletes a named upstream by name unless routing rules still reference it.
func (a *App) RemoveUpstream(name string) error {
	target := strings.ToLower(strings.TrimSpace(name))
	if target == "" {
		return fmt.Errorf("请指定要删除的节点名")
	}
	_, err := a.updateConfig(func(next *config.Config) (bool, error) {
		found := false
		kept := make([]config.NamedUpstream, 0, len(next.Egress.Upstreams))
		for _, u := range next.Egress.Upstreams {
			if strings.EqualFold(u.Name, target) {
				found = true
				continue
			}
			kept = append(kept, u)
		}
		if !found {
			return false, fmt.Errorf("未找到名为 %q 的扩展节点", target)
		}
		next.Egress.Upstreams = kept
		return true, nil
	})
	if err != nil {
		return err
	}
	a.pokeReload()
	return nil
}

// TestSavedUpstream looks up a saved named upstream by name and tests it end-to-end.
func (a *App) TestSavedUpstream(ctx context.Context, name string) UpstreamTestResult {
	target := strings.ToLower(strings.TrimSpace(name))
	for _, u := range a.getCfg().Egress.Upstreams {
		if strings.EqualFold(u.Name, target) {
			return a.TestUpstream(ctx, UpstreamInput{
				Name:           u.Name,
				Type:           u.Type,
				Host:           u.Host,
				Port:           u.Port,
				Username:       u.Username,
				Password:       u.Password,
				TLS:            u.TLS,
				SkipCertVerify: u.SkipCertVerify,
				Via:            u.Via,
			})
		}
	}
	return UpstreamTestResult{Name: target, Error: fmt.Sprintf("未找到名为 %q 的扩展节点", target)}
}

// TestUpstream dials a candidate secondary or chained upstream end-to-end and
// reports both probe latency and the observed public egress IP/region.
func (a *App) TestUpstream(ctx context.Context, input UpstreamInput) UpstreamTestResult {
	cfg := a.getCfg()
	existing := make(map[string]config.NamedUpstream, len(cfg.Egress.Upstreams))
	for _, u := range cfg.Egress.Upstreams {
		existing[strings.ToLower(strings.TrimSpace(u.Name))] = u
	}
	u := resolveUpstreamInput(input, existing)
	if u.Type == "https" {
		u.Type = config.ProxyTypeHTTP
		u.TLS = true
	}
	if u.Type == "" {
		u.Type = config.ProxyTypeHTTP
	}
	u.Via = strings.ToLower(strings.TrimSpace(u.Via))
	if u.Via == "" {
		u.Via = config.UpstreamViaDirect
	}

	res := UpstreamTestResult{Name: u.Name, Via: u.Via}
	if u.Host == "" || u.Port <= 0 || u.Port > 65535 {
		res.Error = "请填写有效的节点地址与端口"
		return res
	}
	var primary relay.Dialer
	if u.Via == config.UpstreamViaProxy {
		var err error
		primary, err = buildProxyDialer(cfg.Egress.Proxy)
		if err != nil {
			res.Error = fmt.Sprintf("前置主代理配置无效: %v", err)
			return res
		}
	}
	d, err := buildSingleUpstreamDialer(u, primary)
	if err != nil {
		res.Error = err.Error()
		return res
	}

	probeCtx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	start := time.Now()
	if err := relay.Probe(probeCtx, d, probeTarget); err != nil {
		res.Error = err.Error()
		return res
	}
	res.OK = true
	res.LatencyMS = time.Since(start).Milliseconds()

	idCtx, idCancel := context.WithTimeout(ctx, 8*time.Second)
	defer idCancel()
	if identity, idErr := lookupEgressIdentity(idCtx, d); idErr == nil {
		res.EgressIdentity = identity
	}
	return res
}

func resolveUpstreamInput(in UpstreamInput, existing map[string]config.NamedUpstream) config.NamedUpstream {
	name := strings.ToLower(strings.TrimSpace(in.Name))
	password := in.Password
	if password == "" && in.KeepPassword {
		if prev, ok := existing[name]; ok {
			password = prev.Password
		}
	}
	return config.NamedUpstream{
		Name:           name,
		Type:           strings.ToLower(strings.TrimSpace(in.Type)),
		Host:           strings.TrimSpace(in.Host),
		Port:           in.Port,
		Username:       in.Username,
		Password:       password,
		TLS:            in.TLS,
		SkipCertVerify: in.SkipCertVerify,
		Via:            strings.ToLower(strings.TrimSpace(in.Via)),
	}
}

func buildProxyDialer(p config.ProxyConfig) (relay.Dialer, error) {
	const timeout = 15 * time.Second
	if strings.TrimSpace(p.Host) == "" || p.Port <= 0 || p.Port > 65535 {
		return nil, fmt.Errorf("未配置有效的主代理地址")
	}
	addr := net.JoinHostPort(p.Host, strconv.Itoa(p.Port))
	switch p.Type {
	case config.ProxyTypeSOCKS5:
		return relay.NewSOCKS5Dialer(addr, p.Username, p.Password, timeout), nil
	case config.ProxyTypeHTTP:
		return relay.NewHTTPConnectDialer(addr, p.Username, p.Password, timeout), nil
	default:
		return nil, fmt.Errorf("不支持的代理类型: %q", p.Type)
	}
}

func buildSingleUpstreamDialer(u config.NamedUpstream, primary relay.Dialer) (relay.Dialer, error) {
	const timeout = 15 * time.Second
	var forward relay.Dialer
	if u.Via == config.UpstreamViaProxy {
		if primary == nil {
			return nil, fmt.Errorf("节点 %q 启用了链式转发，但主代理不可用", u.Name)
		}
		forward = primary
	}
	addr := net.JoinHostPort(u.Host, strconv.Itoa(u.Port))
	switch u.Type {
	case config.ProxyTypeSOCKS5:
		return relay.NewSOCKS5DialerWithOptions(relay.SOCKS5Options{
			Addr:           addr,
			Username:       u.Username,
			Password:       u.Password,
			TLS:            u.TLS,
			SkipCertVerify: u.SkipCertVerify,
			ServerName:     u.Host,
			Timeout:        timeout,
			Forward:        forward,
		}), nil
	case config.ProxyTypeHTTP:
		return relay.NewHTTPConnectDialerWithOptions(relay.HTTPConnectOptions{
			Addr:           addr,
			Username:       u.Username,
			Password:       u.Password,
			TLS:            u.TLS,
			SkipCertVerify: u.SkipCertVerify,
			ServerName:     u.Host,
			Timeout:        timeout,
			Forward:        forward,
		}), nil
	default:
		return nil, fmt.Errorf("节点 %q 使用了不支持的代理类型: %q", u.Name, u.Type)
	}
}

func buildNamedDialers(e config.EgressConfig, primary relay.Dialer) map[string]relay.NamedDialer {
	if len(e.Upstreams) == 0 {
		return nil
	}
	if primary == nil && e.Proxy.Host != "" && e.Proxy.Port > 0 {
		primary, _ = buildProxyDialer(e.Proxy)
	}
	out := make(map[string]relay.NamedDialer, len(e.Upstreams))
	for _, u := range e.Upstreams {
		d, err := buildSingleUpstreamDialer(u, primary)
		if err != nil {
			continue
		}
		out[u.Name] = relay.NamedDialer{
			Dialer:   d,
			Endpoint: fmt.Sprintf("%s · %s:%d", u.Name, u.Host, u.Port),
		}
	}
	return out
}

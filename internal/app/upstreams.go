package app

import (
	"context"
	"fmt"
	"net"
	"strconv"
	"strings"
	"sync/atomic"
	"time"

	"github.com/tght/lan-proxy-gateway/internal/config"
	"github.com/tght/lan-proxy-gateway/internal/relay"
)

// upstreamProbeTarget defaults to probeTarget and may be overridden in tests.
var upstreamProbeTarget = probeTarget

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

// UpstreamTestResult reports latency, previous-hop path status, and observed
// public exit identity for a candidate secondary or chained proxy upstream.
type UpstreamTestResult struct {
	OK             bool            `json:"ok"`
	Name           string          `json:"name"`
	Via            string          `json:"via"`
	ViaEndpoint    string          `json:"via_endpoint,omitempty"`
	ViaOK          bool            `json:"via_ok,omitempty"`
	ViaLatencyMS   int64           `json:"via_latency_ms,omitempty"`
	LatencyMS      int64           `json:"latency_ms,omitempty"`
	EgressIdentity *EgressIdentity `json:"egress_identity,omitempty"`
	Error          string          `json:"error,omitempty"`
}

// UpstreamGroupStatus exposes a configured upstream selector group in status JSON.
type UpstreamGroupStatus struct {
	Name    string   `json:"name"`
	Enabled bool     `json:"enabled"`
	Active  string   `json:"active,omitempty"`
	Members []string `json:"members"`
}

// UpstreamGroupInput carries create/update payloads for an upstream group.
type UpstreamGroupInput struct {
	Name    string   `json:"name"`
	Enabled bool     `json:"enabled"`
	Active  string   `json:"active,omitempty"`
	Members []string `json:"members"`
}

// RuleMigrationResult summarizes a bulk rule switch or copy operation.
type RuleMigrationResult struct {
	Mode     string `json:"mode"` // switch | copy
	From     string `json:"from"`
	To       string `json:"to"`
	Affected int    `json:"affected"`
	Skipped  int    `json:"skipped,omitempty"`
}

type trackedViaDialer struct {
	inner     relay.Dialer
	connected atomic.Bool
	latencyMS atomic.Int64
}

func (d *trackedViaDialer) DialContext(ctx context.Context, network, addr string) (net.Conn, error) {
	start := time.Now()
	conn, err := d.inner.DialContext(ctx, network, addr)
	if err == nil && d.connected.CompareAndSwap(false, true) {
		d.latencyMS.Store(time.Since(start).Milliseconds())
	}
	return conn, err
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

func (a *App) UpstreamGroupStatuses() []UpstreamGroupStatus {
	groups := a.getCfg().Egress.UpstreamGroups
	if len(groups) == 0 {
		return nil
	}
	out := make([]UpstreamGroupStatus, 0, len(groups))
	for _, g := range groups {
		members := make([]string, len(g.Members))
		copy(members, g.Members)
		out = append(out, UpstreamGroupStatus{
			Name:    g.Name,
			Enabled: g.IsEnabled(),
			Active:  g.Active,
			Members: members,
		})
	}
	return out
}

// SetUpstreamGroups atomically replaces egress.upstream_groups and hot-reloads
// a running daemon.
func (a *App) SetUpstreamGroups(inputs []UpstreamGroupInput) error {
	_, err := a.updateConfig(func(next *config.Config) (bool, error) {
		resolved := make([]config.UpstreamGroup, 0, len(inputs))
		for _, in := range inputs {
			resolved = append(resolved, resolveUpstreamGroupInput(in))
		}
		next.Egress.UpstreamGroups = resolved
		return true, nil
	})
	if err != nil {
		return err
	}
	a.pokeReload()
	return nil
}

// UpsertUpstreamGroup adds a new upstream group or updates an existing one by name.
func (a *App) UpsertUpstreamGroup(in UpstreamGroupInput) error {
	_, err := a.updateConfig(func(next *config.Config) (bool, error) {
		resolved := resolveUpstreamGroupInput(in)
		replaced := false
		for i := range next.Egress.UpstreamGroups {
			if strings.EqualFold(next.Egress.UpstreamGroups[i].Name, resolved.Name) {
				next.Egress.UpstreamGroups[i] = resolved
				replaced = true
				break
			}
		}
		if !replaced {
			next.Egress.UpstreamGroups = append(next.Egress.UpstreamGroups, resolved)
		}
		return true, nil
	})
	if err != nil {
		return err
	}
	a.pokeReload()
	return nil
}

// SelectUpstreamGroupActive switches the active member of an upstream group and
// hot-reloads the daemon without touching any routing rules.
func (a *App) SelectUpstreamGroupActive(groupName, memberName string) error {
	gTarget := strings.ToLower(strings.TrimSpace(groupName))
	mTarget := strings.ToLower(strings.TrimSpace(memberName))
	if gTarget == "" || mTarget == "" {
		return fmt.Errorf("请指定节点组名称与要切换的成员节点")
	}
	_, err := a.updateConfig(func(next *config.Config) (bool, error) {
		for i := range next.Egress.UpstreamGroups {
			if strings.EqualFold(next.Egress.UpstreamGroups[i].Name, gTarget) {
				next.Egress.UpstreamGroups[i].Active = mTarget
				return true, nil
			}
		}
		return false, fmt.Errorf("未找到名为 %q 的节点组", gTarget)
	})
	if err != nil {
		return err
	}
	a.pokeReload()
	return nil
}

// SetUpstreamGroupEnabled toggles whether an upstream group actively routes to
// its selected chained node. When disabled, rules targeting this group actively
// degrade straight to the primary proxy without dialing any chained node.
func (a *App) SetUpstreamGroupEnabled(groupName string, enabled bool) error {
	gTarget := strings.ToLower(strings.TrimSpace(groupName))
	if gTarget == "" {
		return fmt.Errorf("请指定节点组名称")
	}
	_, err := a.updateConfig(func(next *config.Config) (bool, error) {
		for i := range next.Egress.UpstreamGroups {
			if strings.EqualFold(next.Egress.UpstreamGroups[i].Name, gTarget) {
				next.Egress.UpstreamGroups[i].Enabled = config.BoolPtr(enabled)
				return true, nil
			}
		}
		return false, fmt.Errorf("未找到名为 %q 的节点组", gTarget)
	})
	if err != nil {
		return err
	}
	a.pokeReload()
	return nil
}

// RemoveUpstreamGroup deletes an upstream group by name unless routing rules
// still reference it.
func (a *App) RemoveUpstreamGroup(name string) error {
	target := strings.ToLower(strings.TrimSpace(name))
	if target == "" {
		return fmt.Errorf("请指定要删除的节点组名")
	}
	_, err := a.updateConfig(func(next *config.Config) (bool, error) {
		found := false
		kept := make([]config.UpstreamGroup, 0, len(next.Egress.UpstreamGroups))
		for _, g := range next.Egress.UpstreamGroups {
			if strings.EqualFold(g.Name, target) {
				found = true
				continue
			}
			kept = append(kept, g)
		}
		if !found {
			return false, fmt.Errorf("未找到名为 %q 的节点组", target)
		}
		next.Egress.UpstreamGroups = kept
		return true, nil
	})
	if err != nil {
		return err
	}
	a.pokeReload()
	return nil
}

// SwitchRoutingAction retargets every routing rule matching fromAction to
// toAction in place, preserving rule order and group labels.
func (a *App) SwitchRoutingAction(fromAction, toAction string) (RuleMigrationResult, error) {
	from := strings.ToLower(strings.TrimSpace(fromAction))
	to := strings.ToLower(strings.TrimSpace(toAction))
	res := RuleMigrationResult{Mode: "switch", From: from, To: to}
	if from == "" || to == "" {
		return res, fmt.Errorf("请指定来源出口和目标出口动作")
	}
	if from == to {
		return res, nil
	}
	changed, err := a.updateConfig(func(next *config.Config) (bool, error) {
		if err := validateRuleTargetAction(next, to); err != nil {
			return false, err
		}
		affected := 0
		for i := range next.Routing.Rules {
			if strings.EqualFold(strings.TrimSpace(next.Routing.Rules[i].Action), from) {
				next.Routing.Rules[i].Action = to
				affected++
			}
		}
		res.Affected = affected
		return affected > 0, nil
	})
	if err != nil {
		return res, err
	}
	if changed {
		a.pokeReload()
	}
	return res, nil
}

// CopyRoutingAction duplicates all rules matching fromAction into new rules
// targeting toAction, skipping entries that already exist for toAction.
func (a *App) CopyRoutingAction(fromAction, toAction, targetGroup string) (RuleMigrationResult, error) {
	from := strings.ToLower(strings.TrimSpace(fromAction))
	to := strings.ToLower(strings.TrimSpace(toAction))
	targetGroup = strings.TrimSpace(targetGroup)
	res := RuleMigrationResult{Mode: "copy", From: from, To: to}
	if from == "" || to == "" {
		return res, fmt.Errorf("请指定来源出口和目标出口动作")
	}
	if from == to {
		return res, fmt.Errorf("来源出口与目标出口不能相同")
	}
	changed, err := a.updateConfig(func(next *config.Config) (bool, error) {
		if err := validateRuleTargetAction(next, to); err != nil {
			return false, err
		}
		existingTo := make(map[string]struct{}, len(next.Routing.Rules))
		for _, r := range next.Routing.Rules {
			if strings.EqualFold(strings.TrimSpace(r.Action), to) {
				key := strings.ToLower(strings.TrimSpace(r.Type)) + "\x00" + strings.ToLower(strings.Trim(strings.TrimSpace(r.Value), "."))
				existingTo[key] = struct{}{}
			}
		}
		toLabel := to
		if name, ok := config.ParseProxyAction(to); ok {
			toLabel = name
		}
		var clones []config.RoutingRule
		skipped := 0
		for _, r := range next.Routing.Rules {
			if !strings.EqualFold(strings.TrimSpace(r.Action), from) {
				continue
			}
			key := strings.ToLower(strings.TrimSpace(r.Type)) + "\x00" + strings.ToLower(strings.Trim(strings.TrimSpace(r.Value), "."))
			if _, dup := existingTo[key]; dup {
				skipped++
				continue
			}
			existingTo[key] = struct{}{}
			grp := targetGroup
			if grp == "" {
				if r.Group != "" {
					grp = fmt.Sprintf("%s · %s", r.Group, toLabel)
				} else {
					grp = fmt.Sprintf("复制规则 · %s", toLabel)
				}
			}
			clones = append(clones, config.RoutingRule{
				Type:    r.Type,
				Value:   r.Value,
				Action:  to,
				Group:   grp,
				Learned: false,
			})
		}
		res.Affected = len(clones)
		res.Skipped = skipped
		if len(clones) == 0 {
			return false, nil
		}
		next.Routing.Rules = append(next.Routing.Rules, clones...)
		return true, nil
	})
	if err != nil {
		return res, err
	}
	if changed {
		a.pokeReload()
	}
	return res, nil
}

func validateRuleTargetAction(cfg *config.Config, action string) error {
	switch action {
	case config.EgressProxy, config.EgressDirect, config.RouteReject:
		return nil
	default:
		name, ok := config.ParseProxyAction(action)
		if !ok {
			return fmt.Errorf("不支持的目标出口动作: %q", action)
		}
		for _, u := range cfg.Egress.Upstreams {
			if strings.EqualFold(u.Name, name) {
				return nil
			}
		}
		for _, g := range cfg.Egress.UpstreamGroups {
			if strings.EqualFold(g.Name, name) {
				return nil
			}
		}
		return fmt.Errorf("目标出口 %q 不存在", name)
	}
}

func resolveUpstreamGroupInput(in UpstreamGroupInput) config.UpstreamGroup {
	members := make([]string, len(in.Members))
	copy(members, in.Members)
	return config.UpstreamGroup{
		Name:    strings.ToLower(strings.TrimSpace(in.Name)),
		Enabled: config.BoolPtr(in.Enabled),
		Active:  strings.ToLower(strings.TrimSpace(in.Active)),
		Members: members,
	}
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
	var viaTracker *trackedViaDialer
	if u.Via == config.UpstreamViaProxy {
		basePrimary, err := buildProxyDialer(cfg.Egress.Proxy)
		if err != nil {
			res.Error = fmt.Sprintf("前置主代理配置无效，无法通过上一个节点的网络测试: %v", err)
			return res
		}
		res.ViaEndpoint = fmt.Sprintf("%s %s:%d", cfg.Egress.Proxy.Type, cfg.Egress.Proxy.Host, cfg.Egress.Proxy.Port)
		viaTracker = &trackedViaDialer{inner: basePrimary}
		primary = viaTracker
	}
	d, err := buildSingleUpstreamDialer(u, primary)
	if err != nil {
		res.Error = err.Error()
		return res
	}

	probeCtx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	start := time.Now()
	if err := relay.Probe(probeCtx, d, upstreamProbeTarget); err != nil {
		if viaTracker != nil {
			res.ViaOK = viaTracker.connected.Load()
			res.ViaLatencyMS = viaTracker.latencyMS.Load()
			if !res.ViaOK {
				res.Error = fmt.Sprintf("前置主代理（%s）连接失败: %v", res.ViaEndpoint, err)
			} else {
				res.Error = fmt.Sprintf("已通过前置主代理（%s）发起连接，但目标节点失败: %v", res.ViaEndpoint, err)
			}
		} else {
			res.Error = err.Error()
		}
		return res
	}
	if viaTracker != nil {
		res.ViaOK = viaTracker.connected.Load()
		res.ViaLatencyMS = viaTracker.latencyMS.Load()
	}
	res.OK = true
	res.LatencyMS = time.Since(start).Milliseconds()

	idCtx, idCancel := context.WithTimeout(ctx, 6*time.Second)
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
	via := strings.ToLower(strings.TrimSpace(in.Via))
	if via == "" {
		if prev, ok := existing[name]; ok && prev.Via != "" {
			via = prev.Via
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
		Via:            via,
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
	if len(e.Upstreams) == 0 && len(e.UpstreamGroups) == 0 {
		return nil
	}
	if primary == nil && e.Proxy.Host != "" && e.Proxy.Port > 0 {
		primary, _ = buildProxyDialer(e.Proxy)
	}
	out := make(map[string]relay.NamedDialer, len(e.Upstreams)+len(e.UpstreamGroups))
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
	for _, g := range e.UpstreamGroups {
		if !g.IsEnabled() {
			// Disabled group: omit from named map so rules targeting proxy:<group>
			// actively degrade straight to the primary proxy without dialing any
			// chained node.
			continue
		}
		active := strings.ToLower(strings.TrimSpace(g.Active))
		if active == "" && len(g.Members) > 0 {
			active = g.Members[0]
		}
		if nd, ok := out[active]; ok && nd.Dialer != nil {
			out[g.Name] = relay.NamedDialer{
				Dialer:   nd.Dialer,
				Endpoint: fmt.Sprintf("%s→%s", g.Name, nd.Endpoint),
			}
		}
	}
	return out
}

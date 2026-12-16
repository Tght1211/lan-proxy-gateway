package console

import (
	"context"
	"fmt"
	"strconv"
	"strings"

	"github.com/tght/lan-proxy-gateway/internal/app"
	"github.com/tght/lan-proxy-gateway/internal/config"
)

var defaultAIChainDomains = []string{
	"openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com",
	"anthropic.com", "claude.ai", "claude.com",
	"antigravity.google", "googleapis.com", "ai.google.dev", "ai.studio",
	"cursor.sh", "cursor.com", "perplexity.ai", "grok.com", "x.ai",
}

func (c *consoleUI) screenUpstreams(ctx context.Context) {
	for {
		c.clearScreen()
		c.banner("链式出口管理")
		upstreams := c.app.UpstreamStatuses()
		groups := c.app.UpstreamGroupStatuses()
		if len(groups) > 0 {
			titleC.Fprintln(c.out, "  [链式出口组]")
			for i, g := range groups {
				state := fmt.Sprintf("启用 · 当前=%s", g.Active)
				if !g.Enabled {
					state = "已关闭 · 主动降级走主代理"
				}
				fmt.Fprintf(c.out, "  G%d. %-10s [%s]  成员: %s\n", i+1, g.Name, state, strings.Join(g.Members, ", "))
			}
			fmt.Fprintln(c.out)
		}
		if len(upstreams) == 0 {
			dimC.Fprintln(c.out, "  暂无已配置的链式/扩展出口。")
			dimC.Fprintln(c.out, "  用途：常规视频走主代理，AI 等域名再跳一层走干净落地出口（失效自动降级主代理）。")
		} else {
			for i, u := range upstreams {
				proto := u.Type
				if u.Type == config.ProxyTypeHTTP && u.TLS {
					proto = "https"
				}
				via := "直连"
				if u.Via == config.UpstreamViaProxy {
					via = "链式·经主代理"
				}
				authTag := ""
				if u.Username != "" {
					authTag = " · 账密认证"
				}
				fmt.Fprintf(c.out, "  %d. %-10s [%-6s] %s:%d  (%s%s)\n",
					i+1, u.Name, proto, u.Host, u.Port, via, authTag)
			}
		}

		fmt.Fprintln(c.out)
		fmt.Fprintln(c.out, "  1  新增 / 更新链式出口")
		fmt.Fprintln(c.out, "  2  测试出口连通性与落地 IP")
		fmt.Fprintln(c.out, "  3  一键添加常用 AI 域名走指定链式出口/组")
		fmt.Fprintln(c.out, "  4  删除链式出口")
		fmt.Fprintln(c.out, "  5  管理链式出口组（新建 / 切换生效节点 / 开关降级）")
		fmt.Fprintln(c.out, "  6  切换 / 拷贝节点规则到其他出口")
		fmt.Fprintln(c.out, "  0  返回")
		titleC.Fprint(c.out, "\n选择：> ")

		switch strings.ToLower(c.readLine()) {
		case "1":
			c.upsertUpstreamInteractive(ctx)
			c.pause()
		case "2":
			c.testUpstreamInteractive(ctx)
			c.pause()
		case "3":
			c.addAIChainRulesInteractive()
			c.pause()
		case "4":
			c.removeUpstreamInteractive()
			c.pause()
		case "5":
			c.manageGroupsInteractive()
			c.pause()
		case "6":
			c.migrateRulesInteractive()
			c.pause()
		case "", "0", "q":
			return
		default:
			warnC.Fprintln(c.out, "  无效选项")
			c.pause()
		}
	}
}

func (c *consoleUI) upsertUpstreamInteractive(ctx context.Context) {
	name := strings.ToLower(strings.TrimSpace(c.ask("  出口代号（如 cc）", "cc")))
	if !config.IsValidUpstreamName(name) {
		badC.Fprintf(c.out, "  代号不合法: %q（仅允许小写字母、数字、-、_）\n", name)
		return
	}

	var prev *app.UpstreamStatus
	for _, u := range c.app.UpstreamStatuses() {
		if u.Name == name {
			copyU := u
			prev = &copyU
			break
		}
	}

	defaultProto := "https"
	defaultHost := ""
	defaultPort := 4443
	defaultUser := ""
	defaultVia := config.UpstreamViaProxy
	defaultSkipVerify := false
	if prev != nil {
		if prev.Type == config.ProxyTypeHTTP && prev.TLS {
			defaultProto = "https"
		} else {
			defaultProto = prev.Type
		}
		defaultHost = prev.Host
		defaultPort = prev.Port
		defaultUser = prev.Username
		defaultVia = prev.Via
		defaultSkipVerify = prev.SkipCertVerify
	}

	proto := strings.ToLower(strings.TrimSpace(c.ask("  协议 (https / http / socks5)", defaultProto)))
	typ := proto
	tlsEnabled := false
	switch proto {
	case "https":
		typ = config.ProxyTypeHTTP
		tlsEnabled = true
	case "http", "socks5":
	default:
		badC.Fprintf(c.out, "  不支持的协议: %q\n", proto)
		return
	}

	host := strings.TrimSpace(c.ask("  服务器地址", defaultHost))
	if host == "" {
		badC.Fprintln(c.out, "  服务器地址不能为空")
		return
	}
	port, err := strconv.Atoi(strings.TrimSpace(c.ask("  端口", strconv.Itoa(defaultPort))))
	if err != nil || port <= 0 || port > 65535 {
		badC.Fprintln(c.out, "  端口无效")
		return
	}

	skipVerify := false
	if tlsEnabled {
		skipVerify = c.yesNo("  跳过 TLS 证书校验（自签证书选 y）?", defaultSkipVerify)
	}

	user := strings.TrimSpace(c.ask("  认证用户名（无认证直接回车）", defaultUser))
	pass := ""
	keepPass := false
	if user != "" {
		if prev != nil && prev.PasswordSet {
			pass = strings.TrimSpace(c.ask("  认证密码（回车保留原密码）", ""))
			keepPass = pass == ""
		} else {
			pass = strings.TrimSpace(c.ask("  认证密码", ""))
		}
	}

	via := strings.ToLower(strings.TrimSpace(c.ask("  转发方式 (proxy=经主代理链式 / direct=直连)", defaultVia)))
	if via != config.UpstreamViaProxy && via != config.UpstreamViaDirect {
		badC.Fprintf(c.out, "  无效的转发方式: %q\n", via)
		return
	}

	in := app.UpstreamInput{
		Name:           name,
		Type:           typ,
		Host:           host,
		Port:           port,
		Username:       user,
		Password:       pass,
		KeepPassword:   keepPass,
		TLS:            tlsEnabled,
		SkipCertVerify: skipVerify,
		Via:            via,
	}
	if err := c.app.UpsertUpstream(in); err != nil {
		badC.Fprintf(c.out, "  保存失败: %v\n", err)
		return
	}
	okC.Fprintf(c.out, "  ✓ 已保存链式出口 %s (%s:%d, via=%s)\n", name, host, port, via)

	if c.yesNo("  立即测试连通性与落地 IP?", true) {
		c.printUpstreamTest(ctx, name)
	}
}

func (c *consoleUI) testUpstreamInteractive(ctx context.Context) {
	upstreams := c.app.UpstreamStatuses()
	if len(upstreams) == 0 {
		warnC.Fprintln(c.out, "  还没有可测试的链式出口，请先新增。")
		return
	}
	def := upstreams[0].Name
	name := strings.ToLower(strings.TrimSpace(c.ask("  输入要测试的出口代号", def)))
	if name == "" {
		return
	}
	c.printUpstreamTest(ctx, name)
}

func (c *consoleUI) printUpstreamTest(ctx context.Context, name string) {
	dimC.Fprintf(c.out, "  正在测试 %s 连通性与落地 IP…\n", name)
	res := c.app.TestSavedUpstream(ctx, name)
	if !res.OK {
		badC.Fprintf(c.out, "  ✗ 测试失败: %s\n", res.Error)
		return
	}
	if res.Via == config.UpstreamViaProxy && res.ViaEndpoint != "" {
		okC.Fprintf(c.out, "  ✓ 链式连通正常（经前置主代理 %s，延迟 %d ms）\n", res.ViaEndpoint, res.LatencyMS)
	} else {
		okC.Fprintf(c.out, "  ✓ 连通正常（via=%s，延迟 %d ms）\n", res.Via, res.LatencyMS)
	}
	if res.EgressIdentity != nil {
		fmt.Fprintf(c.out, "    落地出口 IP: %s (%s %s · %s)\n",
			res.EgressIdentity.IP, res.EgressIdentity.CountryCode, res.EgressIdentity.City, res.EgressIdentity.ISP)
	}
}

func (c *consoleUI) addAIChainRulesInteractive() {
	upstreams := c.app.UpstreamStatuses()
	groups := c.app.UpstreamGroupStatuses()
	if len(upstreams) == 0 && len(groups) == 0 {
		warnC.Fprintln(c.out, "  还没有链式出口，请先选择 1 新增。")
		return
	}
	def := ""
	if len(groups) > 0 {
		def = groups[0].Name
	} else {
		def = upstreams[0].Name
	}
	name := strings.ToLower(strings.TrimSpace(c.ask("  指定 AI 流量使用的链式出口或组代号", def)))
	found := false
	for _, u := range upstreams {
		if u.Name == name {
			found = true
			break
		}
	}
	for _, g := range groups {
		if g.Name == name {
			found = true
			break
		}
	}
	if !found {
		badC.Fprintf(c.out, "  未找到出口或分组 %q\n", name)
		return
	}

	action := config.ProxyAction(name)
	group := "AI 链式 · " + name
	existing := append([]config.RoutingRule(nil), c.app.Cfg.Routing.Rules...)
	indexByDomain := make(map[string]int, len(existing))
	for i, r := range existing {
		if r.Type == config.RuleDomainSuffix {
			indexByDomain[strings.ToLower(strings.Trim(r.Value, "."))] = i
		}
	}
	var added []config.RoutingRule
	updated := 0
	for _, domain := range defaultAIChainDomains {
		if idx, ok := indexByDomain[domain]; ok {
			if existing[idx].Action != action {
				existing[idx].Action = action
				existing[idx].Group = group
				updated++
			}
			continue
		}
		added = append(added, config.RoutingRule{
			Type:   config.RuleDomainSuffix,
			Value:  domain,
			Action: action,
			Group:  group,
		})
	}
	if len(added) == 0 && updated == 0 {
		warnC.Fprintln(c.out, "  常用 AI 域名均已指向该链式出口，无需重复修改。")
		return
	}
	next := make([]config.RoutingRule, 0, len(existing)+len(added))
	next = append(next, added...)
	next = append(next, existing...)
	if err := c.app.SetRoutingRules(next); err != nil {
		badC.Fprintf(c.out, "  保存规则失败: %v\n", err)
		return
	}
	okC.Fprintf(c.out, "  ✓ 已将常用 AI 域名指向 %s（新增 %d 条，更新 %d 条，已热生效）\n", action, len(added), updated)
}

func (c *consoleUI) removeUpstreamInteractive() {
	upstreams := c.app.UpstreamStatuses()
	if len(upstreams) == 0 {
		warnC.Fprintln(c.out, "  当前没有可删除的链式出口。")
		return
	}
	name := strings.ToLower(strings.TrimSpace(c.ask("  输入要删除的出口代号", upstreams[0].Name)))
	if name == "" {
		return
	}
	if err := c.app.RemoveUpstream(name); err != nil {
		badC.Fprintf(c.out, "  删除失败: %v\n", err)
		return
	}
	okC.Fprintf(c.out, "  ✓ 已删除链式出口 %s\n", name)
}

func (c *consoleUI) manageGroupsInteractive() {
	upstreams := c.app.UpstreamStatuses()
	groups := c.app.UpstreamGroupStatuses()
	fmt.Fprintln(c.out, "  a  新建 / 编辑节点组")
	fmt.Fprintln(c.out, "  s  切换组内当前生效节点")
	fmt.Fprintln(c.out, "  t  开启 / 关闭节点组（关闭后主动降级走主代理）")
	fmt.Fprintln(c.out, "  d  删除节点组")
	op := strings.ToLower(strings.TrimSpace(c.ask("  选择操作", "a")))
	switch op {
	case "a":
		if len(upstreams) == 0 {
			warnC.Fprintln(c.out, "  请先至少添加一个链式节点。")
			return
		}
		name := strings.ToLower(strings.TrimSpace(c.ask("  节点组代号（如 ai）", "ai")))
		allNames := make([]string, 0, len(upstreams))
		for _, u := range upstreams {
			allNames = append(allNames, u.Name)
		}
		rawMembers := c.ask("  成员节点（逗号分隔）", strings.Join(allNames, ","))
		var members []string
		for _, p := range strings.Split(rawMembers, ",") {
			if m := strings.ToLower(strings.TrimSpace(p)); m != "" {
				members = append(members, m)
			}
		}
		defActive := ""
		if len(members) > 0 {
			defActive = members[0]
		}
		active := strings.ToLower(strings.TrimSpace(c.ask("  当前生效节点", defActive)))
		enabled := c.yesNo("  立即启用该组?", true)
		if err := c.app.UpsertUpstreamGroup(app.UpstreamGroupInput{
			Name: name, Enabled: enabled, Active: active, Members: members,
		}); err != nil {
			badC.Fprintf(c.out, "  保存失败: %v\n", err)
			return
		}
		okC.Fprintf(c.out, "  ✓ 已保存节点组 %s（启用=%v，当前=%s）\n", name, enabled, active)
	case "s":
		if len(groups) == 0 {
			warnC.Fprintln(c.out, "  还没有节点组。")
			return
		}
		gName := strings.ToLower(strings.TrimSpace(c.ask("  节点组名", groups[0].Name)))
		mName := strings.ToLower(strings.TrimSpace(c.ask("  切换到的成员节点", "")))
		if err := c.app.SelectUpstreamGroupActive(gName, mName); err != nil {
			badC.Fprintf(c.out, "  切换失败: %v\n", err)
			return
		}
		okC.Fprintf(c.out, "  ✓ 节点组 %s 已切换到 %s\n", gName, mName)
	case "t":
		if len(groups) == 0 {
			warnC.Fprintln(c.out, "  还没有节点组。")
			return
		}
		gName := strings.ToLower(strings.TrimSpace(c.ask("  节点组名", groups[0].Name)))
		nextEnabled := c.yesNo("  启用该组（选 n 则关闭并主动降级走主代理）?", true)
		if err := c.app.SetUpstreamGroupEnabled(gName, nextEnabled); err != nil {
			badC.Fprintf(c.out, "  设置失败: %v\n", err)
			return
		}
		if nextEnabled {
			okC.Fprintf(c.out, "  ✓ 已启用节点组 %s\n", gName)
		} else {
			okC.Fprintf(c.out, "  ✓ 已关闭节点组 %s，关联规则将主动降级走主代理\n", gName)
		}
	case "d":
		if len(groups) == 0 {
			warnC.Fprintln(c.out, "  还没有节点组。")
			return
		}
		gName := strings.ToLower(strings.TrimSpace(c.ask("  要删除的节点组名", groups[0].Name)))
		if err := c.app.RemoveUpstreamGroup(gName); err != nil {
			badC.Fprintf(c.out, "  删除失败: %v\n", err)
			return
		}
		okC.Fprintf(c.out, "  ✓ 已删除节点组 %s\n", gName)
	}
}

func (c *consoleUI) migrateRulesInteractive() {
	mode := strings.ToLower(strings.TrimSpace(c.ask("  模式 (switch=原位切换出口 / copy=拷贝一份规则)", "switch")))
	from := strings.ToLower(strings.TrimSpace(c.ask("  来源出口动作（如 proxy:cc）", "")))
	to := strings.ToLower(strings.TrimSpace(c.ask("  目标出口动作（如 proxy:us / proxy:ai / proxy）", "")))
	if from == "" || to == "" {
		return
	}
	if mode == "copy" {
		res, err := c.app.CopyRoutingAction(from, to, "")
		if err != nil {
			badC.Fprintf(c.out, "  拷贝失败: %v\n", err)
			return
		}
		okC.Fprintf(c.out, "  ✓ 已拷贝 %d 条规则到 %s（跳过已存在 %d 条）\n", res.Affected, res.To, res.Skipped)
		return
	}
	res, err := c.app.SwitchRoutingAction(from, to)
	if err != nil {
		badC.Fprintf(c.out, "  切换失败: %v\n", err)
		return
	}
	okC.Fprintf(c.out, "  ✓ 已将 %d 条规则从 %s 切换到 %s\n", res.Affected, res.From, res.To)
}

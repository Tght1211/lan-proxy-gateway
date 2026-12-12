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
		fmt.Fprintln(c.out, "  3  一键添加常用 AI 域名走指定链式出口")
		fmt.Fprintln(c.out, "  4  删除链式出口")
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
	okC.Fprintf(c.out, "  ✓ 连通正常（via=%s，延迟 %d ms）\n", res.Via, res.LatencyMS)
	if res.EgressIdentity != nil {
		fmt.Fprintf(c.out, "    落地出口 IP: %s (%s %s · %s)\n",
			res.EgressIdentity.IP, res.EgressIdentity.CountryCode, res.EgressIdentity.City, res.EgressIdentity.ISP)
	}
}

func (c *consoleUI) addAIChainRulesInteractive() {
	upstreams := c.app.UpstreamStatuses()
	if len(upstreams) == 0 {
		warnC.Fprintln(c.out, "  还没有链式出口，请先选择 1 新增。")
		return
	}
	def := upstreams[0].Name
	name := strings.ToLower(strings.TrimSpace(c.ask("  指定 AI 流量使用的链式出口代号", def)))
	found := false
	for _, u := range upstreams {
		if u.Name == name {
			found = true
			break
		}
	}
	if !found {
		badC.Fprintf(c.out, "  未找到出口 %q\n", name)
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

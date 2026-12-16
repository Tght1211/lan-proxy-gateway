package cmd

import (
	"encoding/json"
	"fmt"
	"strings"

	"github.com/spf13/cobra"
	"github.com/tght/lan-proxy-gateway/internal/app"
	"github.com/tght/lan-proxy-gateway/internal/config"
)

func init() {
	var typ, host string
	var port int
	command := &cobra.Command{Use: "egress", Short: "仅配置设备流量出口，保留 Mac 系统代理和 DNS"}
	proxy := &cobra.Command{Use: "proxy", Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		if err := a.SetEgress(cmd.Context(), config.EgressConfig{Mode: config.EgressProxy, Proxy: config.ProxyConfig{Type: typ, Host: host, Port: port}}, true); err != nil {
			return err
		}
		fmt.Fprintln(cmd.OutOrStdout(), "设备代理出口已更新，Mac 系统设置未修改")
		return nil
	}}
	proxy.Flags().StringVar(&typ, "type", "socks5", "http|socks5")
	proxy.Flags().StringVar(&host, "host", "127.0.0.1", "代理地址")
	proxy.Flags().IntVar(&port, "port", 7897, "代理端口")
	var failAction string
	failCmd := &cobra.Command{Use: "fail-action", Short: "配置代理异常时的兜底策略（direct|reject|keep-proxy）", Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		if err := a.SetProxyFailAction(failAction); err != nil {
			return err
		}
		fmt.Fprintln(cmd.OutOrStdout(), "代理故障兜底策略已更新")
		return nil
	}}
	failCmd.Flags().StringVar(&failAction, "action", config.ProxyFailDirect, "direct|reject|keep-proxy")

	upstreamsCmd := &cobra.Command{Use: "upstreams", Short: "管理扩展/链式代理出口节点"}
	var upstreamsListJSON bool
	upstreamsListCmd := &cobra.Command{Use: "list", Short: "列出已配置的扩展出口节点", Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		list := a.UpstreamStatuses()
		if list == nil {
			list = []app.UpstreamStatus{}
		}
		if upstreamsListJSON {
			return json.NewEncoder(cmd.OutOrStdout()).Encode(list)
		}
		if len(list) == 0 {
			fmt.Fprintln(cmd.OutOrStdout(), "暂无扩展/链式代理节点")
			return nil
		}
		for _, u := range list {
			proto := u.Type
			if u.Type == config.ProxyTypeHTTP && u.TLS {
				proto = "https"
			}
			viaLabel := "直连该节点"
			if u.Via == config.UpstreamViaProxy {
				viaLabel = "链式(经主代理)"
			}
			fmt.Fprintf(cmd.OutOrStdout(), "- %-14s %-6s %s:%d  [%s]\n", u.Name, proto, u.Host, u.Port, viaLabel)
		}
		return nil
	}}
	upstreamsListCmd.Flags().BoolVar(&upstreamsListJSON, "json", false, "JSON 输出")

	var upstreamsJSON string
	upstreamsSetCmd := &cobra.Command{Use: "set", Short: "替换全部扩展/链式代理节点", Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, args []string) error {
		var inputs []app.UpstreamInput
		if err := json.Unmarshal([]byte(upstreamsJSON), &inputs); err != nil {
			return fmt.Errorf("解析扩展节点 JSON 失败: %w", err)
		}
		a, err := app.New()
		if err != nil {
			return err
		}
		if err := a.SetUpstreams(inputs); err != nil {
			return err
		}
		fmt.Fprintf(cmd.OutOrStdout(), "已保存 %d 个扩展出口节点\n", len(inputs))
		return nil
	}}
	upstreamsSetCmd.Flags().StringVar(&upstreamsJSON, "upstreams-json", "[]", "扩展节点 JSON 数组")

	var addName, addType, addHost, addUser, addPass, addVia string
	var addPort int
	var addTLS, addSkipVerify bool
	upstreamsAddCmd := &cobra.Command{Use: "add", Short: "新增或更新一个扩展/链式代理节点", Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		keepPass := !cmd.Flags().Changed("password")
		in := app.UpstreamInput{
			Name:           addName,
			Type:           addType,
			Host:           addHost,
			Port:           addPort,
			Username:       addUser,
			Password:       addPass,
			KeepPassword:   keepPass,
			TLS:            addTLS,
			SkipCertVerify: addSkipVerify,
			Via:            addVia,
		}
		if err := a.UpsertUpstream(in); err != nil {
			return err
		}
		fmt.Fprintf(cmd.OutOrStdout(), "已保存扩展出口节点 %s（%s:%d，via=%s）\n", addName, addHost, addPort, addVia)
		return nil
	}}
	upstreamsAddCmd.Flags().StringVar(&addName, "name", "", "节点代号（如 cc）")
	upstreamsAddCmd.Flags().StringVar(&addType, "type", "http", "http|https|socks5")
	upstreamsAddCmd.Flags().StringVar(&addHost, "host", "", "节点主机名或 IP")
	upstreamsAddCmd.Flags().IntVar(&addPort, "port", 4443, "节点端口")
	upstreamsAddCmd.Flags().StringVar(&addUser, "username", "", "认证用户名（可选）")
	upstreamsAddCmd.Flags().StringVar(&addPass, "password", "", "认证密码（可选，更新时省略则保留原密码）")
	upstreamsAddCmd.Flags().BoolVar(&addTLS, "tls", false, "启用 TLS（HTTPS 代理）")
	upstreamsAddCmd.Flags().BoolVar(&addSkipVerify, "skip-cert-verify", false, "跳过 TLS 证书校验")
	upstreamsAddCmd.Flags().StringVar(&addVia, "via", config.UpstreamViaProxy, "proxy（经主代理链式转发）| direct（直连此节点）")
	_ = upstreamsAddCmd.MarkFlagRequired("name")
	_ = upstreamsAddCmd.MarkFlagRequired("host")

	upstreamsRemoveCmd := &cobra.Command{Use: "remove <name>", Aliases: []string{"rm", "delete"}, Short: "删除指定扩展/链式代理节点", Args: cobra.ExactArgs(1), RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		if err := a.RemoveUpstream(args[0]); err != nil {
			return err
		}
		fmt.Fprintf(cmd.OutOrStdout(), "已删除扩展出口节点 %s\n", args[0])
		return nil
	}}

	var testUpstreamJSON string
	var testUpstreamAsJSON bool
	upstreamsTestCmd := &cobra.Command{Use: "test [name]", Short: "测试扩展/链式代理节点连通性与出口 IP", Args: cobra.MaximumNArgs(1), RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		var res app.UpstreamTestResult
		if len(args) == 1 {
			res = a.TestSavedUpstream(cmd.Context(), args[0])
		} else {
			var input app.UpstreamInput
			if err := json.Unmarshal([]byte(testUpstreamJSON), &input); err != nil {
				return fmt.Errorf("解析测试节点 JSON 失败: %w", err)
			}
			res = a.TestUpstream(cmd.Context(), input)
		}
		if testUpstreamAsJSON || len(args) == 0 {
			return json.NewEncoder(cmd.OutOrStdout()).Encode(res)
		}
		if !res.OK {
			return fmt.Errorf("节点 %s 测试失败: %s", res.Name, res.Error)
		}
		if res.Via == config.UpstreamViaProxy && res.ViaEndpoint != "" {
			fmt.Fprintf(cmd.OutOrStdout(), "节点 %s 链式连通正常（经前置主代理 %s，总延迟 %d ms）\n", res.Name, res.ViaEndpoint, res.LatencyMS)
		} else {
			fmt.Fprintf(cmd.OutOrStdout(), "节点 %s 连通正常（via=%s，延迟 %d ms）\n", res.Name, res.Via, res.LatencyMS)
		}
		if res.EgressIdentity != nil {
			fmt.Fprintf(cmd.OutOrStdout(), "落地出口 IP: %s (%s %s · %s)\n",
				res.EgressIdentity.IP, res.EgressIdentity.CountryCode, res.EgressIdentity.City, res.EgressIdentity.ISP)
		}
		return nil
	}}
	upstreamsTestCmd.Flags().StringVar(&testUpstreamJSON, "upstream-json", "{}", "待测试节点 JSON（未传节点名时使用）")
	upstreamsTestCmd.Flags().BoolVar(&testUpstreamAsJSON, "json", false, "JSON 输出")

	upstreamsCmd.AddCommand(upstreamsListCmd, upstreamsAddCmd, upstreamsRemoveCmd, upstreamsSetCmd, upstreamsTestCmd)

	groupsCmd := &cobra.Command{Use: "groups", Aliases: []string{"group"}, Short: "管理链式出口节点组（支持手动切换生效节点与开关主动降级）"}
	var groupsListJSON bool
	groupsListCmd := &cobra.Command{Use: "list", Short: "列出已配置的链式节点组", Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		list := a.UpstreamGroupStatuses()
		if list == nil {
			list = []app.UpstreamGroupStatus{}
		}
		if groupsListJSON {
			return json.NewEncoder(cmd.OutOrStdout()).Encode(list)
		}
		if len(list) == 0 {
			fmt.Fprintln(cmd.OutOrStdout(), "暂无链式出口节点组")
			return nil
		}
		for _, g := range list {
			state := fmt.Sprintf("启用 · 当前=%s", g.Active)
			if !g.Enabled {
				state = "已关闭 · 主动降级走主代理"
			}
			fmt.Fprintf(cmd.OutOrStdout(), "- %-14s [%s]  成员: %s\n", g.Name, state, strings.Join(g.Members, ", "))
		}
		return nil
	}}
	groupsListCmd.Flags().BoolVar(&groupsListJSON, "json", false, "JSON 输出")

	var groupsJSON string
	groupsSetCmd := &cobra.Command{Use: "set", Short: "替换全部链式出口节点组", Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, args []string) error {
		var inputs []app.UpstreamGroupInput
		if err := json.Unmarshal([]byte(groupsJSON), &inputs); err != nil {
			return fmt.Errorf("解析节点组 JSON 失败: %w", err)
		}
		a, err := app.New()
		if err != nil {
			return err
		}
		if err := a.SetUpstreamGroups(inputs); err != nil {
			return err
		}
		fmt.Fprintf(cmd.OutOrStdout(), "已保存 %d 个链式节点组\n", len(inputs))
		return nil
	}}
	groupsSetCmd.Flags().StringVar(&groupsJSON, "groups-json", "[]", "节点组 JSON 数组")

	var grpName, grpActive, grpMembers string
	var grpEnabled bool
	groupsAddCmd := &cobra.Command{Use: "add", Short: "新增或更新一个链式出口节点组", Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		var members []string
		for _, part := range strings.Split(grpMembers, ",") {
			if m := strings.TrimSpace(part); m != "" {
				members = append(members, m)
			}
		}
		in := app.UpstreamGroupInput{
			Name:    grpName,
			Enabled: grpEnabled,
			Active:  grpActive,
			Members: members,
		}
		if err := a.UpsertUpstreamGroup(in); err != nil {
			return err
		}
		fmt.Fprintf(cmd.OutOrStdout(), "已保存节点组 %s（启用=%v，成员=%s）\n", grpName, grpEnabled, strings.Join(members, ","))
		return nil
	}}
	groupsAddCmd.Flags().StringVar(&grpName, "name", "", "节点组代号（如 ai）")
	groupsAddCmd.Flags().StringVar(&grpMembers, "members", "", "组成员节点列表，逗号分隔（如 cc,us）")
	groupsAddCmd.Flags().StringVar(&grpActive, "active", "", "当前生效节点（默认取首个成员）")
	groupsAddCmd.Flags().BoolVar(&grpEnabled, "enabled", true, "是否启用节点组（false 时主动降级走主代理）")
	_ = groupsAddCmd.MarkFlagRequired("name")

	groupsSelectCmd := &cobra.Command{Use: "select <group> <member>", Short: "切换节点组当前生效的成员节点", Args: cobra.ExactArgs(2), RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		if err := a.SelectUpstreamGroupActive(args[0], args[1]); err != nil {
			return err
		}
		fmt.Fprintf(cmd.OutOrStdout(), "节点组 %s 已切换到 %s\n", args[0], args[1])
		return nil
	}}

	groupsEnableCmd := &cobra.Command{Use: "enable <group>", Short: "启用链式节点组", Args: cobra.ExactArgs(1), RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		if err := a.SetUpstreamGroupEnabled(args[0], true); err != nil {
			return err
		}
		fmt.Fprintf(cmd.OutOrStdout(), "已启用节点组 %s\n", args[0])
		return nil
	}}

	groupsDisableCmd := &cobra.Command{Use: "disable <group>", Short: "关闭链式节点组（主动降级走前一个节点代理）", Args: cobra.ExactArgs(1), RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		if err := a.SetUpstreamGroupEnabled(args[0], false); err != nil {
			return err
		}
		fmt.Fprintf(cmd.OutOrStdout(), "已关闭节点组 %s，关联规则将主动降级走主代理\n", args[0])
		return nil
	}}

	groupsRemoveCmd := &cobra.Command{Use: "remove <name>", Aliases: []string{"rm", "delete"}, Short: "删除指定链式出口节点组", Args: cobra.ExactArgs(1), RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		if err := a.RemoveUpstreamGroup(args[0]); err != nil {
			return err
		}
		fmt.Fprintf(cmd.OutOrStdout(), "已删除节点组 %s\n", args[0])
		return nil
	}}

	groupsCmd.AddCommand(groupsListCmd, groupsAddCmd, groupsSetCmd, groupsSelectCmd, groupsEnableCmd, groupsDisableCmd, groupsRemoveCmd)

	command.AddCommand(proxy, failCmd, upstreamsCmd, groupsCmd, &cobra.Command{Use: "direct", Args: cobra.NoArgs, RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		return a.SetEgress(cmd.Context(), config.EgressConfig{Mode: config.EgressDirect}, false)
	}})
	rootCmd.AddCommand(command)
}

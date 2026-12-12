package cmd

import (
	"encoding/json"
	"fmt"
	"runtime"

	"github.com/spf13/cobra"

	"github.com/tght/lan-proxy-gateway/internal/app"
)

var localProxyJSON bool

var localProxyCmd = &cobra.Command{
	Use:   "local-proxy",
	Short: "一键将本机系统代理接入或断开本网关的 HTTP 代理（不改旁路由上游出口）",
}

var localProxyStatusCmd = &cobra.Command{
	Use:   "status",
	Short: "查看本机系统代理是否已接入本网关 HTTP 代理",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		st := a.LocalSystemProxyStatus()
		if localProxyJSON {
			return json.NewEncoder(cmd.OutOrStdout()).Encode(st)
		}
		if !st.Supported {
			fmt.Fprintln(cmd.OutOrStdout(), "本机系统代理: 当前系统不支持自动配置")
			return nil
		}
		if st.Enabled {
			guardLabel := "守卫开启"
			if !st.Guard {
				guardLabel = "守卫关闭"
			}
			fmt.Fprintf(cmd.OutOrStdout(), "本机系统代理: 已开启 (127.0.0.1:%d, %s)\n", st.Port, guardLabel)
			return nil
		}
		if st.Conflict && st.Current != "" {
			fmt.Fprintf(cmd.OutOrStdout(), "本机系统代理: 未开启（当前由外部代理接管: %s）\n", st.Current)
			return nil
		}
		fmt.Fprintln(cmd.OutOrStdout(), "本机系统代理: 未开启")
		return nil
	},
}

var localProxyOnCmd = &cobra.Command{
	Use:   "on",
	Short: "一键开启本机系统代理，指向本网关的 HTTP 代理端口",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		st, err := a.SetLocalSystemProxy(cmd.Context(), true)
		if err != nil {
			return err
		}
		if localProxyJSON {
			return json.NewEncoder(cmd.OutOrStdout()).Encode(st)
		}
		fmt.Fprintf(cmd.OutOrStdout(), "本机系统代理已开启: 127.0.0.1:%d\n", st.Port)
		return nil
	},
}

var localProxyOffCmd = &cobra.Command{
	Use:   "off",
	Short: "一键关闭指向本网关的本机系统代理",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		if !a.Running() && runtime.GOOS == "darwin" {
			maybeElevate()
		}
		st, err := a.SetLocalSystemProxy(cmd.Context(), false)
		if err != nil {
			return err
		}
		if localProxyJSON {
			return json.NewEncoder(cmd.OutOrStdout()).Encode(st)
		}
		if st.Conflict && st.Current != "" {
			fmt.Fprintf(cmd.OutOrStdout(), "本网关系统代理已关闭（保留外部系统代理: %s）\n", st.Current)
			return nil
		}
		fmt.Fprintln(cmd.OutOrStdout(), "本机系统代理已关闭")
		return nil
	},
}

var localProxyGuardCmd = &cobra.Command{
	Use:   "guard [on|off]",
	Short: "开启或关闭系统代理定时守卫（每 15 秒检测防外部抢占）",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		var enable bool
		switch args[0] {
		case "on", "true", "1":
			enable = true
		case "off", "false", "0":
			enable = false
		default:
			return fmt.Errorf("参数必须为 on 或 off，收到: %q", args[0])
		}
		a, err := app.New()
		if err != nil {
			return err
		}
		st, err := a.UpdateLocalSystemProxy(cmd.Context(), app.LocalSystemProxyUpdate{Guard: &enable})
		if err != nil {
			return err
		}
		if localProxyJSON {
			return json.NewEncoder(cmd.OutOrStdout()).Encode(st)
		}
		if st.Guard {
			fmt.Fprintln(cmd.OutOrStdout(), "系统代理守卫已开启（每 15 秒检测防抢占）")
		} else {
			fmt.Fprintln(cmd.OutOrStdout(), "系统代理守卫已关闭")
		}
		return nil
	},
}

func init() {
	localProxyStatusCmd.Flags().BoolVar(&localProxyJSON, "json", false, "机器可读 JSON 输出")
	localProxyOnCmd.Flags().BoolVar(&localProxyJSON, "json", false, "机器可读 JSON 输出")
	localProxyOffCmd.Flags().BoolVar(&localProxyJSON, "json", false, "机器可读 JSON 输出")
	localProxyGuardCmd.Flags().BoolVar(&localProxyJSON, "json", false, "机器可读 JSON 输出")
	localProxyCmd.AddCommand(localProxyStatusCmd, localProxyOnCmd, localProxyOffCmd, localProxyGuardCmd)
}

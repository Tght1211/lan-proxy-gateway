package cmd

import (
	"encoding/json"
	"fmt"
	"strings"

	"github.com/fatih/color"
	"github.com/spf13/cobra"

	"github.com/tght/lan-proxy-gateway/internal/app"
	"github.com/tght/lan-proxy-gateway/internal/gateway"
)

var statusJSON bool

var statusCmd = &cobra.Command{
	Use:   "status",
	Short: "查看当前运行状态（--json 输出机器可读）",
	RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		s := a.Status()
		if statusJSON {
			b, _ := json.MarshalIndent(s, "", "  ")
			fmt.Println(string(b))
			return nil
		}
		title := color.New(color.FgCyan, color.Bold)
		title.Println("== lan-proxy-gateway · 状态 ==")
		fmt.Printf("  配置:   %v (%s)\n", s.Configured, s.ConfigFile)
		fmt.Printf("  运行:   %v\n", s.Running)
		if s.Egress == "proxy" {
			fmt.Printf("  出口:   代理 (%s)\n", s.Proxy)
		} else {
			fmt.Printf("  出口:   直连\n")
		}
		if len(s.Upstreams) > 0 {
			fmt.Printf("  链式/扩展出口 (%d 个):\n", len(s.Upstreams))
			for _, u := range s.Upstreams {
				proto := u.Type
				if u.Type == "http" && u.TLS {
					proto = "https"
				}
				via := "直连"
				if u.Via == "proxy" {
					via = "链式·经主代理"
				}
				fmt.Printf("    - %-12s %-6s %s:%d [%s]\n", u.Name, proto, u.Host, u.Port, via)
			}
		}
		if len(s.UpstreamGroups) > 0 {
			fmt.Printf("  链式节点组 (%d 个):\n", len(s.UpstreamGroups))
			for _, g := range s.UpstreamGroups {
				state := fmt.Sprintf("启用 · 当前=%s", g.Active)
				if !g.Enabled {
					state = "已关闭 · 主动降级走主代理"
				}
				fmt.Printf("    - %-12s [%s] 成员: %s\n", g.Name, state, strings.Join(g.Members, ", "))
			}
		}
		fmt.Println()
		fmt.Println(gateway.DeviceGuide(s.Gateway))
		return nil
	},
}

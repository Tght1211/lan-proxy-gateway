package cmd

import (
	"encoding/json"
	"fmt"
	"io"

	"github.com/spf13/cobra"

	"github.com/tght/lan-proxy-gateway/internal/app"
	"github.com/tght/lan-proxy-gateway/internal/config"
)

var (
	routingRulesJSON    string
	routingExpectedJSON string
	routingListJSON     bool
	routingFromAction   string
	routingToAction     string
	routingCopyGroup    string
	routingMigrateJSON  bool
)

var routingCmd = &cobra.Command{
	Use:   "routing",
	Short: "管理域名分流规则",
}

// Empty arrays are meaningful. Missing fields must never turn a
// conditional edit into an unconditional replacement.
type routingUpdate struct {
	Rules    []config.RoutingRule `json:"rules"`
	Expected []config.RoutingRule `json:"expected"`
}

func readRoutingUpdate(r io.Reader) (routingUpdate, error) {
	var update routingUpdate
	decoder := json.NewDecoder(r)
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&update); err != nil {
		return routingUpdate{}, fmt.Errorf("解析规则更新: %w", err)
	}
	if update.Rules == nil || update.Expected == nil || decoder.Decode(new(any)) != io.EOF {
		return routingUpdate{}, fmt.Errorf("请输入单个 JSON 对象，包含 rules 和 expected 两个数组")
	}
	return update, nil
}

var routingSetCmd = &cobra.Command{
	Use:   "set",
	Short: "替换全部分流规则",
	RunE: func(cmd *cobra.Command, args []string) error {
		var update routingUpdate
		stdin, err := cmd.Flags().GetBool("stdin")
		if err != nil {
			return err
		}
		conditional := cmd.Flags().Changed("expected-rules-json")
		if stdin {
			if conditional || cmd.Flags().Changed("rules-json") {
				return fmt.Errorf("--stdin 不能与规则参数同时使用")
			}
			update, err = readRoutingUpdate(cmd.InOrStdin())
			if err != nil {
				return err
			}
		} else {
			if err := json.Unmarshal([]byte(routingRulesJSON), &update.Rules); err != nil {
				return fmt.Errorf("解析规则 JSON: %w", err)
			}
			if conditional {
				if err := json.Unmarshal([]byte(routingExpectedJSON), &update.Expected); err != nil {
					return fmt.Errorf("解析规则基线 JSON: %w", err)
				}
			}
		}
		a, err := app.New()
		if err != nil {
			return err
		}
		if stdin || conditional {
			err = a.SetRoutingRulesIfUnchanged(update.Rules, update.Expected)
		} else {
			err = a.SetRoutingRules(update.Rules)
		}
		if err != nil {
			return err
		}
		fmt.Fprintf(cmd.OutOrStdout(), "已应用 %d 条分流规则\n", len(update.Rules))
		return nil
	},
}

var routingListCmd = &cobra.Command{
	Use:   "list",
	Short: "按优先级列出分流规则（含自动学习标记）",
	RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		rules := a.Cfg.Routing.Rules
		if routingListJSON {
			return json.NewEncoder(cmd.OutOrStdout()).Encode(rules)
		}
		if len(rules) == 0 {
			fmt.Fprintln(cmd.OutOrStdout(), "暂无分流规则，全部流量使用默认出口")
			return nil
		}
		for i, rule := range rules {
			marker := ""
			if rule.Group != "" {
				marker += "  [" + rule.Group + "]"
			}
			if rule.Learned {
				marker += "  [自动学习]"
			}
			fmt.Fprintf(cmd.OutOrStdout(), "%2d. %-14s %-40s %s%s\n", i+1, rule.Type, rule.Value, rule.Action, marker)
		}
		return nil
	},
}

var routingSwitchCmd = &cobra.Command{
	Use:   "switch",
	Short: "将指定出口动作的全部规则一键切换到另一个节点/节点组/主代理",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		res, err := a.SwitchRoutingAction(routingFromAction, routingToAction)
		if err != nil {
			return err
		}
		if routingMigrateJSON {
			return json.NewEncoder(cmd.OutOrStdout()).Encode(res)
		}
		fmt.Fprintf(cmd.OutOrStdout(), "已将 %d 条规则从 %s 切换到 %s\n", res.Affected, res.From, res.To)
		return nil
	},
}

var routingCopyCmd = &cobra.Command{
	Use:   "copy",
	Short: "将指定出口动作的规则拷贝一份到另一个节点/节点组",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		a, err := app.New()
		if err != nil {
			return err
		}
		res, err := a.CopyRoutingAction(routingFromAction, routingToAction, routingCopyGroup)
		if err != nil {
			return err
		}
		if routingMigrateJSON {
			return json.NewEncoder(cmd.OutOrStdout()).Encode(res)
		}
		fmt.Fprintf(cmd.OutOrStdout(), "已从 %s 拷贝 %d 条规则到 %s（跳过已存在 %d 条）\n", res.From, res.Affected, res.To, res.Skipped)
		return nil
	},
}

func init() {
	routingSetCmd.Flags().Bool("stdin", false, "从标准输入读取包含 rules 与 expected 数组的 JSON 对象")
	routingSetCmd.Flags().StringVar(&routingExpectedJSON, "expected-rules-json", "", "仅当现有规则与此基线一致时应用")
	routingSetCmd.Flags().StringVar(&routingRulesJSON, "rules-json", "[]", "规则 JSON 数组")
	routingListCmd.Flags().BoolVar(&routingListJSON, "json", false, "JSON 输出")
	routingSwitchCmd.Flags().StringVar(&routingFromAction, "from", "", "来源出口动作（如 proxy:cc）")
	routingSwitchCmd.Flags().StringVar(&routingToAction, "to", "", "目标出口动作（如 proxy:us / proxy:ai / proxy）")
	routingSwitchCmd.Flags().BoolVar(&routingMigrateJSON, "json", false, "JSON 输出")
	_ = routingSwitchCmd.MarkFlagRequired("from")
	_ = routingSwitchCmd.MarkFlagRequired("to")
	routingCopyCmd.Flags().StringVar(&routingFromAction, "from", "", "来源出口动作（如 proxy:cc）")
	routingCopyCmd.Flags().StringVar(&routingToAction, "to", "", "目标出口动作（如 proxy:us / proxy:ai）")
	routingCopyCmd.Flags().StringVar(&routingCopyGroup, "group", "", "拷贝后的规则分组名（留空自动追加目标后缀）")
	routingCopyCmd.Flags().BoolVar(&routingMigrateJSON, "json", false, "JSON 输出")
	_ = routingCopyCmd.MarkFlagRequired("from")
	_ = routingCopyCmd.MarkFlagRequired("to")
	routingCmd.AddCommand(routingSetCmd, routingListCmd, routingSwitchCmd, routingCopyCmd)
}

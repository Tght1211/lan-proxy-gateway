# 命令行参考

[文档目录](README.md) · [CLI 安装](download.md#linux) · [图文手册](user-guide.md)

Mac App 用户无需执行这些命令；Linux（`amd64` / `arm64`）与 macOS CLI 共用同一套核心命令。示例端口和地址应替换为自己的配置；下面需要管理员权限的命令会修改服务或网络状态。

## 查看状态与诊断快照

```bash
gateway --version
gateway status
gateway status --json
gateway agent snapshot           # 输出完整配置（不含密码）与实时运行遥测 JSON
gateway service status
gateway hotspot status           # 仅 macOS
```

状态包含配置路径；日志路径以实际状态为准。`gateway status` 给出的候选设备 IP 不保证未占用，子网掩码应按实际网络填写。`hotspot status` 是 macOS 热点检测，不会替你开启系统互联网共享。

## 初始化与核心启停

```bash
sudo gateway install             # 首次配置、启动、选择是否开机自启
sudo gateway start
sudo gateway start --foreground  # 前台排障
sudo gateway restart             # 会中断当前连接
sudo gateway stop
```

App 和 CLI 连接同一个后台核心。退出界面或终端菜单不等于停止核心；停用前先为设备 [恢复网络](user-guide.md#stop)。`sudo gateway` 不带参数会进入简易控制面板。

## 只配置设备流量出口与故障兜底

```bash
gateway egress proxy --type http --host 127.0.0.1 --port 7897
gateway egress proxy --type socks5 --host 127.0.0.1 --port 7897
gateway egress direct

# 配置上游代理故障时的全局兜底策略（v4.6.0+，保存后热加载）
gateway egress fail-action --action direct      # 默认：自动切直连，避免局域网设备断网
gateway egress fail-action --action reject      # 拒绝连接，防止直连泄漏（fail-closed）
gateway egress fail-action --action keep-proxy  # 保持走代理等待恢复，不自动回退
```

选择与上游对应的一种协议即可。这些命令保留 Mac 的系统代理和 DNS；上游软件必须已经运行。`fail-action` 统一作用于透明 TCP、显式 HTTP / PAC 以及已匹配/自学习规则；上游代理恢复后自动回切。配置保存后可通过 `gateway status --json`（检查 `proxy_fail_action`）与实际新连接验证。

## macOS 热点模式

先在系统完成以太网到 Wi-Fi 的互联网共享，再操作接管：

```bash
gateway hotspot enable
sudo gateway restart
```

停止接管或切回静态网关分别使用下列命令；按目的选择，不要整段依次执行：

```bash
gateway hotspot disable  # 停止接管，保留系统热点
# 或 gateway hotspot use-lan  # 切换到静态网关模式
sudo gateway restart
```

CLI 的模式修改保存配置后要重启应用；App 中的对应操作会协调重新应用与确认。系统热点名称、密码、信道仍在 macOS 设置。

## HTTP / PAC

建议使用 App 的设置界面。CLI 配置通过 `gateway http-proxy set` 的标准输入传入 JSON。结构、保留密码和免密来源字段见 [Agent 命令参考](../internal/agentskill/content/lan-proxy-gateway/references/commands.md#lan-manual-http-proxy)，使用与运行核心一致的版本。

保存字段不是任意局部补丁：先读取现有状态，保留未打算修改的端口、认证、用户名等配置；不要将凭据放在 shell 历史中。PAC 共用该 HTTP 服务，不需要另开端口。

## 分流规则

```bash
gateway routing list --json
```

大批量编辑支持 `gateway routing set --stdin`。标准输入为单个 JSON 对象，必须包含完整的新规则数组 `rules` 和读取时的原始规则数组 `expected`。如果有并发更新，写入会被拒绝，请重新读取、合并再应用。空的 `rules` 数组会清空所有规则。

写入使用 `gateway routing set --rules-json '<完整规则数组>'`。**这是替换整份规则，不是追加一条。** 先读取、保留其他规则与原顺序，再构造完整数组；不要把单条示例当成可直接执行的追加命令。新手用 App 的“配置规则 → 添加 → 查看变更 → 应用规则”更容易检查影响。

类型为 `src-ip`、`domain`、`domain-suffix`、`ip-cidr`；动作支持 `proxy`、`proxy:<节点或组名>`、`direct`、`reject`。设备策略优先，同类规则按全局顺序首次命中。

### 链式出口节点组与规则迁移（v4.7.1）

先用 `gateway egress upstreams list` 和 `gateway egress groups list` 核对现有节点和组。下面的示例假设已有 `alpha` 和 `beta` 两个节点，且 `ai` 组名尚未使用。`add` 也能更新同名组。

```bash
gateway egress groups add --name ai --members alpha,beta --active alpha
gateway egress groups select ai beta
gateway egress groups list --json
```

只有出口为 `proxy:ai` 的规则会跟随该组。`gateway egress groups disable ai` 让这些连接走主代理，`gateway egress groups enable ai` 恢复选中的成员。

- `gateway routing switch --from proxy:alpha --to proxy:ai` 会原位修改指向 `proxy:alpha` 的**所有**规则。如果只调整一部分，请在 App 中逐条选定出口。
- `gateway routing copy --from proxy:alpha --to proxy:ai` 保留原规则并在末尾添加副本，目标出口上已有的相同条目会跳过。原规则优先匹配，拷贝后请用 `gateway routing list` 检查顺序。

## 自动学习与导出 Agent Skill

```bash
# 自学习操作（需要核心运行中）
gateway learning accept example.com
gateway learning ignore example.com
gateway learning restore example.com
gateway learning undo example.com
gateway learning configure '<完整学习设置 JSON>'

# 导出官方外部 AI Agent Skill 压缩包（全平台通用）
gateway skill export --output ./lan-proxy-gateway-skill.zip
```

详细 JSON 字段与安全约束见 [Agent 命令参考](../internal/agentskill/content/lan-proxy-gateway/references/commands.md)。

## 全平台差异说明（macOS 与 Linux）

- **全平台共用**：`install`、`start` / `stop` / `restart`、`status`、`agent snapshot`、`egress`（含 `fail-action`）、`routing`、`http-proxy`、`learning`、`skill export`、`service`、`update`。
- **macOS 特性**：使用 `launchd` 开机自启；独有 `hotspot` 热点接管与 `system-proxy` 命令；`v4.6.0+` 启用静态透明旁路由时自动处理 Apple Silicon `net.link.generic.system.hwcksum_rx` 校验和并在停止时恢复，且自动感知局域网 IP 漂移。
- **Linux 特性**：使用 `systemd` 开机自启与 `iptables` 透明转发，无 `hotspot` / `system-proxy` 命令。

## 系统服务

```bash
sudo gateway service install
sudo gateway service uninstall
gateway service status
```

macOS 使用 launchd，Linux 使用 systemd。卸载网关前应先移除开机服务、停止核心并恢复客户端网络，不能只删除可执行文件。

## 更新

```bash
gateway update
```

下载阶段保留当前用户代理环境，需要替换程序时再提权。正在运行的核心更新后会尝试恢复运行；检查命令回执、`gateway --version`、`gateway status` 和设备新连接。失败时先读错误，不要反复重启或删配置。

`--yes` 会跳过确认，留给明确授权的自动化场景。更新器可能显示 v3→v4 的历史迁移提醒；v3 用户按 [迁移说明](migration-v4.md) 处理，普通 v4 小版本升级不需要先删除现有配置。App 用户优先用 [App 更新流程](user-guide.md#update)。

## macOS 系统代理（独立的高级功能）

```bash
gateway system-proxy status --json
gateway system-proxy on --type http --host 127.0.0.1 --port 7897
gateway system-proxy off
```

这些命令明确修改 macOS 网络服务的系统代理，并同步网关出口；`off` 会切回直连。仅想给局域网设备共享代理时用 `gateway egress`，不要把系统代理开关当作必做步骤。

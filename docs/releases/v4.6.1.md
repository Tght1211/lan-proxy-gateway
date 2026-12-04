# v4.6.1 — 配套 Agent Skill、全平台 CLI 参考与中英文文档同步

发布于 2026-12-05。

本次更新基于 v4.6.0 运行代码，全面同步**官方内置与导出的 AI Agent Skill**、**全平台（macOS / Linux）CLI 命令参考**及**中英文 README / 设备指南**，确保直接通过 AI Agent 接管配置与排障的新手用户也能获得与最新核心和桌面端完全一致的能力。

## 本次更新

- **官方 Agent Skill 升级（内置于核心与 `lan-proxy-gateway-skill.zip`）**：
  - `SKILL.md` 新增**新手端到端引导流程**（自动识别 macOS / Linux、协助选择 PAC/HTTP / 静态网关 / 热点三种模式并验证连通），同步最新的 5 页面 Bento 桌面控制台结构（顶栏实时网速/延迟、设备接入 PAC 二维码与行内策略、设置页「网络诊断」中心与分级日志）。
  - `references/commands.md` 补全 `gateway egress fail-action --action direct|reject|keep-proxy` 命令、端到端代理熔断排查要点、Apple Silicon macOS `hwcksum_rx` 自动管理说明、PS5 透明旁路由保留公网 IPv6 Remote Play 指引，以及 Linux / macOS 全平台 CLI 差异说明。
  - `scripts/gateway_inspect.py` 只读快照脚本新增有界的 `runtime.egress_health`（`proxy_down`、最近 5 条熔断/恢复事件、告警与失败统计数）和 `runtime.components`（核心子组件运行与崩溃状态），并补充单元测试。
- **全平台 CLI 与设备文档同步**：
  - 更新 [命令行参考](https://github.com/Tght1211/lan-proxy-gateway/blob/v4.6.1/docs/commands.md)，补充 `gateway egress fail-action`、`gateway agent snapshot`、`gateway learning`、`gateway skill export` 以及 macOS / Linux 全平台命令对照说明。
  - 更新 [PS5 接入指南](https://github.com/Tght1211/lan-proxy-gateway/blob/v4.6.1/docs/ps5-setup.md)，补充静态透明网关与路由器公网 IPv6 桥接并存（YouTube 解锁 + 异地 Remote Play 同时可用）及 Apple Silicon 校验和自动修复说明。
  - 更新中英文 README（`README.md` / `README_EN.md`）、[App 功能参考](https://github.com/Tght1211/lan-proxy-gateway/blob/v4.6.1/docs/app.md) 与 [Agent Skill 说明](https://github.com/Tght1211/lan-proxy-gateway/blob/v4.6.1/docs/agent-skill.md)。

## 升级说明

- **正在使用外部 AI Agent Skill 的用户**：请从本 Release 下载最新的 `lan-proxy-gateway-skill.zip`（或在更新 App / CLI 后运行 `gateway skill export`）替换旧版 Skill 目录，即可让 AI Agent 识别 `fail-action`、`egress_health` 与组件健康状态。
- **v4.6.0 用户**：网络数据面与 macOS 界面功能与 v4.6.0 一致；若希望核心内嵌的 `gateway skill export` 输出最新版 Skill，建议同步升级至 v4.6.1。保留全部已有配置、规则与学习记录。

## 验证范围

- Go 全量竞态测试 `go test -race ./...` 通过，含新增 `internal/agentskill/inspect_test.py` 针对 `egress_health` 与 `components` 有界裁剪的回归测试。
- macOS Swift 模型测试（`./macos/test-models.sh`）与 `scripts/render-release-notes.py` 校验通过。
- GitHub Actions `macos-15` 流水线自动构建全平台 CLI、universal macOS DMG、最新 `lan-proxy-gateway-skill.zip` 与 `SHA256SUMS`。

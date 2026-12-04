# v4.6.2 — 原生兼容 Clash Verge / Mihomo TUN 共存（修复 Issue #12）

发布于 2026-12-05。

针对用户反馈的 **#12（电脑端开启 Clash Verge TUN 模式后频繁断连、iPhone 提示该 Wi-Fi 没有网络连接）**，本版本实现**宿主机 TUN 模式零配置自动共存**：Mac / Linux 本机可继续常开 Clash Verge / Mihomo / sing-box TUN 模式，同时运行 `lan-proxy-gateway` 为手机、电视和游戏机共享代理。

## 本次更新

- **自动检测宿主机 TUN 并避让 Fake-IP 网段（`198.18.0.0/16` → `198.19.0.0/16`）**：
  - 根因定位：Clash Verge / Mihomo TUN 默认占用 `198.18.0.0/18` 并劫持 53 端口 DNS，与 `lan-proxy-gateway` 默认 `198.18.0.0/16` 冲突，导致转发查询 `captive.apple.com` 等域名拿回 Clash 签发的 `198.18.x.x` 后，被中继判定 `fake-ip 映射缺失` 而断开，引发 iPhone 误报无网络。
  - 核心启动时自动探测路由表：若默认 `198.18.0.0/16` 指向宿主机 `utun*` / `tun*` 虚拟网卡，自动将运行时有效 Fake-IP 网段切换至 RFC 2544 另一段 **`198.19.0.0/16`**（不改动用户原始 `gateway.yaml`），与 Clash TUN 彻底隔离。
- **运行中随时开关 TUN 不断连（`realLookup` 兜底 + 宿主机 TUN 透传）**：
  - 即使网关先启动、用户中途才开启 Clash Verge TUN，中继在遇到未命中本机 Fake-IP 池的 `198.18.x.x` 连接时，会优先通过 `realLookup` 反查上游 DNS 还原真实域名（如 `captive.apple.com`），其次在检测到宿主机 TUN 重叠时透传交由上游代理/TUN 解析，不再误杀连接。
  - `watchConfig` 每 10 秒自动同步宿主机 TUN 检测状态。
- **诊断中心、Agent Skill 与 FAQ 同步**：
  - `/api/stats` 新增 `host_tun` 状态字段，macOS App **「设置 → 网络诊断」** 与一键诊断报告直观展示 TUN 共存与网段避让状态。
  - 同步更新内置与导出的官方 Agent Skill（`SKILL.md`、`references/commands.md`、`scripts/gateway_inspect.py`）及 [常见问题](https://github.com/Tght1211/lan-proxy-gateway/blob/v4.6.2/docs/faq.md)。

## 升级说明

- **正在同时使用 Clash Verge / Mihomo TUN 模式的用户**：升级至 v4.6.2 后点击「更新并重启核心」，即可自动启用 `198.19.0.0/16` 独立 Fake-IP 网段与 TUN 共存。
- **注意**：当宿主机开启 TUN 模式时，本网关判定为「本机直连（`DIRECT`）」的流量发出后仍会经宿主机 TUN 规则路由；若希望直连完全绕过代理软件，可关闭 TUN 改用系统代理。

## 验证范围

- Go 全量竞态测试 `go test -race ./...` 通过（含新增 `TestParseRouteInterface`、`TestResolveHostTUNStatus`、`TestRefreshHostTUNMidSession`、`TestServerFakeIPFallbackToRealLookup`、`TestServerFakeIPForeignTUNPassthrough` 与 `inspect_test.py` 的 `host_tun` 裁剪测试）。
- macOS Swift 模型测试（`./macos/test-models.sh`）通过，GitHub Actions `macos-15` 全平台打包与校验通过。

# Changelog

## v4.7.3 - 2026-12-28

- **HTTP 代理同端口原生支持 Clash / Mihomo 订阅（`/clash.yaml`）**：按请求 `Host` 动态生成对应节点地址（默认节点名 `lan-proxy-gateway`），支持 `?mode=rule`（默认，内网与国内直连）、`?mode=gateway`（全交网关分流）与 `?name=` 自定义节点名。
- **严格订阅鉴权与防隧道绕过**：未认证响应绝不嵌入密码；经本机回环隧道传入外部 `Host` 时强制要求 `Authorization: Basic` 认证，与代理转发的 `Proxy-Authorization` 严格隔离。
- **macOS 控制台一键复制与凭据展示**：在网络总览状态条、设备接入 HTTP/PAC 页、设置页及接入向导中新增本机/局域网 Clash 订阅一键复制；开启 Basic 认证时动态展示用户名与密码，并自动在局域网订阅链接中对特殊字符做 URL 编码拼接（不向状态 JSON 或 Agent 接口泄露密码）。
- 完整变更与升级说明见 [v4.7.3 发布说明](docs/releases/v4.7.3.md)。

## v4.7.2 - 2026-12-16

本版包含 v4.7.1 标签的改动。该标签在 macOS 15 测试阶段发现时间戳兼容问题，未发布安装包。

- 修复带小数秒的时间戳导致节点测速或实时状态无法读取的问题。
- 重做 macOS 的网络总览、配置规则、设备接入、流量记录和设置。支持放大拓扑、按设备查看最近连接、组合筛选和 `⌘K` 快速查找。
- 内置规则库新增 13 组可选服务，共 35 条。预览会跳过已有规则覆盖的域名，切页和切换主题时保留未提交的规则草稿。
- 链式出口支持节点组。规则可用 `proxy:<组名>` 跟随当前成员，关闭组时回到主代理。App、CLI 和交互式终端均可管理节点组、批量切换或拷贝规则。
- 测速分别报告前置代理和链式节点的状态，修复未指定 `via` 时可能丢失原链路设置的问题。运行状态显示核心实际使用的故障策略。
- 新增 `gateway routing set --stdin`，支持大规则集和写入前的基线校验。文本编辑器按行提示错误，防止无效动作被静默保存。
- 完整变更与升级说明见 [v4.7.2 发布说明](docs/releases/v4.7.2.md)。

## v4.7.0 - 2026-12-13

- **原生多出口与链式代理（Chained Proxy）**：支持在 `egress.upstreams` 中配置多个命名扩展节点（HTTP / HTTPS TLS / SOCKS5，含账密认证、`skip_cert_verify` 与 `via: proxy | direct` 两跳链式转发），路由规则新增 `proxy:<节点名>` 动作，可让大流量视频继续走主代理，AI 等敏感域名自动经主代理再跳一层走自建干净落地节点；透明转发与显式 HTTP/PAC/本机代理双通路统一生效。
- **链式节点失效自动降级回主代理**：当命名链式节点不可达或拨号超时时，自动无缝降级回主代理兜底（标记 `Fallback` 并在流量记录中切回主代理出口），既不断网也不静默降级直连。
- **CLI、交互式 TUI 与 macOS 控制台全面同步**：
  - 新增 `gateway egress upstreams add / list / remove / test <节点名>` 与 `gateway status` 链式出口展示，交互式 TUI 菜单新增 `5  链式出口管理`（支持一键配置 16 个常用 AI 域名走指定链式出口）。
  - macOS App「配置规则」新增 **「链式出口」** 标签页（支持 Clash YAML 节点一键解析导入、实测延迟与落地公网 IP/地区/ISP）、分流规则编辑器支持选择链式出口与一键添加 AI 链式模板；「流量记录」以金色 `链式·<代号>` 标签直观区分链式连接。
- **本机系统代理一键接管与防抢占守卫**：新增 `gateway local-proxy` CLI、`/api/local-proxy` 接口、后台每 15 秒冲突守卫以及 macOS 侧边栏/状态栏/总览一键开关。
- **macOS 互联网共享网桥并存透明接管**：主网 `en*` 静态透明网关模式下自动检测活跃的 macOS 互联网共享网桥（含 `bridge100`），同步挂载高优先级 PF 锚点并与主网设备完全共存。
- **macOS 客户端稳定性与界面体验优化**：
  - 修复关闭主窗口后点击 Dock / 应用程序图标及状态栏「打开控制台」无法重新拉起窗口的问题，状态栏菜单改为 `NSMenuDelegate` 按需构建并缓存矢量图标以显著降低后台内存与 CPU 占用。
  - 重构网络总览中间状态栏为两行结构化面板（单行完整展示 IPv6 公网出口与流式核心组件胶囊），优化侧边栏版本号胶囊防折行截断。
- **Docker Linux 链式端到端审计套件**：`tools/linux-audit` 新增 `chained` 测试套件，在真实 Linux 容器中端到端验证主代理 + TLS/账密链式转发 + 链式宕机自动降级主代理。
- 完整变更与升级说明见 [v4.7.0 发布说明](docs/releases/v4.7.0.md)。

## v4.6.2 - 2026-12-05

- 实现宿主机 Clash Verge / Mihomo / sing-box TUN 模式自动共存（修复 #12）：启动时检测到宿主机 `utun` / `tun` 占用 `198.18.0.0/16` 自动将有效 Fake-IP 网段避让至 `198.19.0.0/16`；运行中开启 TUN 时自动启用 `realLookup` 域名反查与透传，消除 `fake-ip 映射缺失` 断连与 iPhone 误报无网络。
- 在 `/api/stats`、macOS App「设置 → 网络诊断」、官方 Agent Skill 及 FAQ 中同步展示 TUN 共存状态与排查说明。
- 完整变更与升级说明见 [v4.6.2 发布说明](docs/releases/v4.6.2.md)。

## v4.6.1 - 2026-12-05

- 同步升级内置与导出的官方 Agent Skill（`SKILL.md`、`references/commands.md`、`scripts/gateway_inspect.py`）：补充新手全流程引导、`gateway egress fail-action`、Apple Silicon `hwcksum_rx` 与 PS5/IPv6 排障，并在只读快照脚本中新增有界的 `egress_health` 与 `components` 监控输出。
- 同步更新全平台（macOS / Linux）CLI 命令参考、中英文 README、App 功能参考、Agent Skill 说明与 PS5 静态网关指南。
- 完整变更与升级说明见 [v4.6.1 发布说明](docs/releases/v4.6.1.md)。

## v4.6.0 - 2026-12-05

- 修复 Apple Silicon macOS 透明旁路由（PF `rdr`）下的 TCP 校验和丢包问题，启用时自动管理 `hwcksum_rx` 并在停止时安全恢复。
- 强化端到端代理健康探测与全局直连兜底（覆盖透明 TCP、显式 HTTP/PAC 与已匹配/自学习规则），新增 `gateway egress fail-action` 命令。
- 启用网关时强制刷新实时 LAN IP，并在后台守护进程自动感知与修复局域网 IP 漂移。
- 全面重塑 macOS 桌面端视觉与布局：分层深色质感、新主题「深海极光」、品牌侧边栏、顶栏实时网速/延迟胶囊、网络总览 Bento KPI 卡片与点阵蓝图拓扑。
- 升级设备接入（3 模式对比、PS5/Switch/手机分步指引、PAC 二维码、行内设备策略）、流量记录（暂停刷新/首响应耗时/彩色标签）、自学习批量操作，以及设置页内置「网络诊断中心」与全高日志筛选。
- 完整变更与升级说明见 [v4.6.0 发布说明](docs/releases/v4.6.0.md)。

## v4.5.7

- 新增 16 张真实截图的完整使用手册，重写中英文 README 和各类设备接入说明。
- Release 自动生成安装包选择表，并检查版本与实际附件名称。
- 新增 Docker Linux CLI 验证工具、功能对照和缺陷复现记录。
- 主分支同步 v4.5.3–v4.5.6 已发布代码；App / 代理核心运行功能延续 v4.5.6。
- Linux fake-IP UDP、直连切代理后 UDP 监听器缺失、Linux 测试编译障碍仍未修复，详见 [v4.5.7 发布说明](docs/releases/v4.5.7.md)。

## v4.5.6 - 2026-11-04

- HTTP / HTTPS 代理支持指定 TCP 来源 IP 免密，保留其他来源认证，名单支持热更新。
- 规则编辑器新增 Diff、后台变更合并和逐条冲突选择，保留交错分组的全局优先级。
- 修复只打开编辑器就产生虚假修改，以及修改预设目标后重复添加导致的崩溃。
- 规则保存与后台学习共用跨进程事务，拒绝旧快照覆盖，配置采用原子替换。
- 同步 macOS 设置、Agent 摘要、配置示例和回归测试；App 与运行中的核心须同时升级。
- 完整变更与升级说明见 [v4.5.6 发布说明](docs/releases/v4.5.6.md)。

## v4.5.5 - 2026-10-27

- 代理端口每 5 秒检查一次，与慢速域名恢复探测分离，支持及时取消。
- 修复出口健康状态并发访问及切换不同代理拨号器时的崩溃。
- TCP 中继复用 64 KiB 缓冲区，减少内存分配并保留字节统计与半关闭语义。
- macOS UDP 中继绑定 PF 重定向的回环地址，修复原始目标查询及回包地址匹配。
- PlayStation STUN 域名使用真实 IP，避免 fake-IP 中继改变 NAT 穿透映射；未确认整体远程连接耗时明显缩短。
- 完整变更与升级说明见 [v4.5.5 发布说明](docs/releases/v4.5.5.md)。

## v4.5.4 - 2026-10-09

- macOS App 支持直接下载并安装更新，显示进度、允许取消，安装后自动重新打开。
- 更新包校验 SHA-256、应用标识、版本、架构与代码签名，替换失败时恢复旧 App。
- 正确比较版本号，避免误报旧版本为更新；开发预览可升级到对应正式版本。
- 核心随 App 下载，可在更新页面一键更新并按需重启，保留现有配置和规则。
- 完整更新说明与首次升级要求见 [v4.5.4 发布说明](docs/releases/v4.5.4.md)。

## v4.5.3 - 2026-10-05

- 拓扑灰色闲置设备超过一台时默认折叠，支持展开 / 收起，恢复流量后自动显示活跃节点。
- 流量记录支持为目标域名快捷保存直连 / 代理规则，读取最新配置并核验保存结果，保留设备策略优先级。
- 规则编辑器新增可拖动分隔条、紧凑表格、搜索、来源筛选和 25 / 50 / 100 条分页，保留完整草稿与真实优先级。
- 网络详情弹窗按内容及屏幕尺寸适配，短信息更紧凑，长内容可滚动。
- 完整更新说明与升级要求见 [v4.5.3 发布说明](docs/releases/v4.5.3.md)。

## v4.5.2

- 简化分流规则编辑器，移除代理源／资产视角切换，改为全部规则／代理／直连／拒绝一层筛选，保留分组、混合动作和全局优先级。
- 新增独立百度直连探测，代理模式下仍记录直连健康；出口卡片、拓扑与全局摘要按出口读取数据，兼容旧核心。
- 修复拓扑图标点击命中区域，图标、文字和节点内部空白均可打开对应面板，保留动画层的性能优化。
- 本地开发包不再把模板版本 `0.0.0` 显示为正式版本，未标记版本明确显示为开发预览。
- 同步 Agent Skill 的分出口探测说明与只读摘要。
- 完整更新说明与升级要求见 [v4.5.2 发布说明](docs/releases/v4.5.2.md)。

## v4.5.1

- 包含网络工作台、性能优化、分类自学习与新版 Agent Skill 的完整更新。
- 拆分拓扑节点构建表达式，修复 CI 编译器类型推断超时，不改变界面布局。
- v4.5.0 为未发布的失败构建；正式 Release 使用 v4.5.1，保留原标签与历史。
- 完整更新说明、升级边界与验证见 [v4.5.1 发布说明](docs/releases/v4.5.1.md)。

## v4.5.0（未发布）

- 统一原生网络工作台：可滚动总览、自然尺寸拓扑和下方出口卡片，移除独立网络出口菜单；季度代理 / 直连用量与全局出口健康分开说明。
- 页面缓存保留筛选、滚动和编辑状态，隐藏页面暂停投影与动画；缓存流量、健康、路径与文本绘制，减少导航和拓扑重复计算。
- 新版 direct-first 自学习保存精确域名代理规则；配置确认次数、保存方式、响应预算与临时退避，保留显式策略和旧版规则。
- 自学习新增状态、服务、路由、范围分类、组合搜索与50条分页，覆盖10000条规则及稳定标识回归。
- 同步官方 Agent Skill、只读摘要与分类分页脚本、真实管理 API 认证和安全边界；软件升级后需更新 Agent 中的 Skill 副本。
- 更新中英文 README、运行截图与使用文档。完整内容及升级边界见 [v4.5.0 发布说明](docs/releases/v4.5.0.md)。

## v4.4.0 - 2026-09-28

- 新增 Mac 互联网共享热点接管，Switch / PS5 可自动获取地址接入，保留 Mac 原有网络设置。
- 增加真实接管状态、可交互 Wi-Fi 拓扑和共用分流规则入口。
- 按设备、域名和实际代理入口持久化用量，重点区分代理端口流量与本机直连；旧记录保留为未分类。
- 修复 launchd 核心更新与 QUIC 阻止被 fake-IP UDP 转发绕过的问题。
- 完整变更、统计口径及升级说明见 [v4.4.0 发布说明](docs/releases/v4.4.0.md)。

## v4.3.0 - 2026-09-23

### 新功能

- **手动 HTTP 代理与 PAC**：设备可通过 Wi-Fi 或浏览器代理设置接入，无需修改网关和 DNS。支持 HTTP 请求、HTTPS CONNECT、可选用户名密码认证，以及同端口的 `/proxy.pac` 自动配置。服务默认关闭，仅接受本机、私有地址和链路本地地址来源。
- **持久化流量历史**：按日期、设备 IP 和接入方式统计上传、下载及连接数；长连接实时计数，支持日期范围查询，重启后保留历史。持久化统计不保存访问网址，异常断电可能丢失最后约 5 秒数据。
- **由用户确认的学习建议**：代理失败、直连回退收到响应后积累证据；建议可确认、忽略、恢复观察或撤销，不再自动写入永久学习规则，也不覆盖显式规则。
- **共享路由预设**：核心与 App 共用 14 组、76 条默认规则。新建配置自动带入预设，已有配置和空规则列表保持原样；设备级规则优先于域名规则。
- **外部 Agent 接入**：新增 `gateway agent snapshot`、`gateway skill export` 和 `gateway learning`。App 可导出 Skill ZIP 和安装说明；快照不包含代理密码，导出包不包含本机配置或凭据。
- **设备与网络工具**：增加 UDP fake-IP 转发、设备临时直连保护、NAT/STUN 与 UPnP 诊断、子网及在线设备探测、可用 IP 推荐和 DNS 响应缓存。UDP fake-IP 流量通过直连转发，不代表支持上游 UDP 代理。

### macOS App

- 重组网络总览、设备接入、访问记录和设置页面，整合实时吞吐、流量拓扑及历史查询。
- 提供网关接入、手动 HTTP 代理和 PAC 三种设备接入指引。
- 接入代理认证设置、学习建议操作及外部 Agent Skill 导出。
- 更新菜单栏图标、应用图标和界面组件组织，保留主题与路由编辑能力。

### 安全与稳定性

- **管理 API 独立认证**：除绑定 `127.0.0.1` 外，管理 API 现在要求独立的 Bearer 令牌，防止 LAN 客户端通过 HTTP 转发或 CONNECT 操作管理接口。核心启动时生成权限为 `0600` 的 `api-token`，CLI 与 App 自动读取；局域网代理账号不具备管理权限。
- **修复代理超时回退**：上游拨号耗尽超时后，直连回退获得独立拨号时间；客户端取消或总截止时间到达后不再重试。显式代理规则及拒绝回退策略仍按配置执行。
- DNS 默认使用内部端口 `1053`，网关将设备访问的标准 `53` 端口映射到内部监听；发生端口冲突时自动选择并保存备用端口，不终止已有监听进程。
- 修复 HTTP CONNECT 缓冲连接的半关闭、握手取消、长连接实时计数、UDP 会话并发访问、重复启动 UDP 服务和 STUN 截断报文处理。
- 支持子服务故障重启、可配置的代理故障策略、LAN 捕获范围及可选 IPv6 阻断；出口失败统计按设备和目标聚合，减少偶发失败造成的告警。

升级时请同步更新 macOS App 与核心并重启核心；管理 API 现在要求独立的本地认证令牌。完整说明见 [v4.3.0 发布说明](docs/releases/latest.md)。

## v4.2.0 - 2026-08-01

### 自学习 2.0（出口健康状态机）

- 域名级状态机：normal → directTest → directHold，代理连续失败 3 次（或快速域名 1 次）即切直连测试；直连有效后固定直连并每 3 分钟探测代理恢复。
- 代理恢复探测成功后切回代理并自动移除对应的学习直连规则，同时标记为"快速域名"——之后该域名代理只要 1 次失败立即切直连，响应更快。
- 探测连续 3 次失败则固定直连并标记告警。
- 代理"连上了但零返回数据"也计入失败，不再只认拨号失败。
- 学习规则统一归入"自动学习"分组，可在编辑器中单独编辑或删除。

### 全局出口异常告警

- 每 30 秒探测上游代理端口；不可用时全部设备立即强制直连（reject 规则仍生效），恢复后自动切回。
- App 在代理异常或存在告警域名时显示红色呼吸灯边框 + 顶部告警横幅，展示已采取措施时间线和"切换直连后仍访问异常"的设备/域名列表。
- stats API 新增 `egress_health` 字段（代理状态、措施、告警域名、直连后仍失败记录）。

### 设备级前置开关

- 新规则类型 `src-ip`：按设备 IP 强制直连/代理，优先级最高，命中即定出口并跳过所有域名规则。
- 设备与服务页每台设备加"默认/强制直连/强制代理"选择器，写入"设备开关"分组。

### 分流规则分组与编辑器重构

- 规则支持 `group` 元数据字段；编辑器改为左侧分组目录 + 右侧规则窗格，告别默认全展开。
- 内置预设分组：YouTube、Netflix、Disney+、AI 服务、Telegram；支持自定义分组、整组动作批量设置、跨组移动规则、跨组重复规则提醒。
- 文本模式用 `# == 分组: 名称 ==` 标记分组，往返不丢。
- 规则行视觉重做：动作改为彩色胶囊，移动/删除合并为溢出菜单，本地序号 + 全局优先级区间。

### 修复与体验

- 配置自愈：代理模式下 Normalize 强制 `fake_ip=true`、`quic_block=true`，修复 v4.0.0 写入的不安全默认值（YouTube 打不开的根因）。
- 运行日志显示横向/纵向滚动条，自动刷新时水平位置固定在最左。
- 开机自启开关旁增加"已开启/已关闭"文字状态，深色主题下可辨。
- 安装 CLI 后提示"新版核心需重启后生效"并提供一键重启核心按钮。
- 设备智能打标：基于流量域名自动识别 Switch/PlayStation/电脑/手机，设备 10 分钟无流量即失效，手动标签持久保留且始终优先。

### 文档

- README 重构为简短首页 + `docs/` 分层文档索引（设备接入、AI 配置提示词、App 说明、v3→v4 迁移、实机结果）。

## v4.1.0 - 2026-07-24

### macOS App

- Rebuilt the native App around four sections: network overview (interactive traffic topology, throughput and latency/jitter/availability), devices & services (usage ranking, ping-probed onboarding wizard), connection history (connection-level outcomes with filter chips and success rate), and settings.
- Added a routing rules editor with drag reordering and Clash-style text mode; learned rules round-trip a trailing `# 自动学习` comment.
- Added four built-in themes (暖沙米 default, 经典浅色, 石墨深色, 海雾蓝), each with its own palette, corner radius, typography, shadows and background texture.
- Added sheet-based proxy configuration with a non-privileged connectivity test, update check against GitHub releases, and a unified scrollable page scaffold.

### Gateway core

- Added ordered first-match routing rules (`domain`, `domain-suffix`, `ip-cidr` → `proxy`/`direct`/`reject`) with hot reload.
- Recorded connection outcomes in history: rejected, dial-failed with classified reasons, and no-data connections.
- Added proxy→direct fallback with conservative auto-learning: a host whose proxy dial fails but direct retry succeeds three times within 24 hours is promoted to a deletable learned direct rule, persisted across restarts and surfaced via `/api/stats`.
- Bounded in-memory connection history to 2000 records and 72 hours; nothing is written to disk.

### CLI

- Added `gateway routing list [--json]` showing rule priority and the learned marker.
- Added `gateway system-proxy test` to probe a candidate proxy without saving it.

### Fixed

- Persist fake-IP-to-domain mappings across gateway restarts instead of losing every active device mapping with the daemon process.
- Extend the default idle retention from 10 minutes to 7 days and raise the bounded LRU capacity for long-lived phone, TV, and console caches.
- Rate-limit repeated missing fake-IP warnings per address while continuing to reject unknown mappings safely.
- Save cache snapshots atomically with mode `0600`, validate restored entries, and ignore corrupt, expired, duplicate, or out-of-range data without blocking DNS startup.

## v4.0.4 - 2026-07-21

### Device onboarding

- Added a same-subnet device IP recommendation to `gateway status`, preferring `.112` while avoiding the gateway host and router addresses.
- Changed terminal guidance to mirror device network fields: manual/static IP, subnet mask, Android prefix length, gateway/router, both DNS fields, device proxy, and Android Private DNS.
- Clarified that the device IP is unique per device while gateway and DNS all use the gateway host address.

### Documentation

- Reorganized the README around prerequisites, installation, first-time setup, proxy configuration, and verification.
- Added annotated Nintendo Switch and Android network-setting screenshots.
- Added a copy-ready prompt for terminal-capable AI tools to install, configure, verify, and print device settings safely.
- Unified DNS guidance across Switch, PS5, phones, TVs, Apple TV, and the FAQ.
- Replaced the failing dynamic Star History image with a repository-local chart generated from GitHub Stargazer data.

## v4.0.3 - 2026-07-21

### Fixed

- Fixed HTTP CONNECT requests containing duplicate `Host` headers, which caused some mixed HTTP/SOCKS proxy endpoints to close every LAN connection with `unexpected EOF`.
- Fixed successful HTTP CONNECT tunnels being closed through the response body lifecycle when the upstream returned a standard bodyless `200 Connection established` response.
- Added regression coverage for strict CONNECT header handling, bodyless successful responses, and safe loading of configurations left by pre-release UDP experiments.

### Documentation

- Added real-device Fast.com and Nintendo Switch results, including YouTube access through the LAN gateway.
- Clarified that gateway and the external proxy do not require TUN, that QUIC falls back to TCP in proxy mode, and that node selection and routing remain the external proxy software's responsibility.
- Corrected phone and PlayStation setup guidance for DNS, NAT expectations, and external routing rules.

## v4.0.2 - 2026-07-20

### Fixed

- Fixed the relay incorrectly terminating every long-lived TCP connection after two minutes. The drain timeout now starts only after one direction reaches EOF, preventing video streams such as YouTube from being interrupted and reconnected.
- Preserved Go's optimized TCP copy path, including zero-copy `splice` on Linux, by recording transfer totals after each copy direction completes instead of wrapping every write.

## v4.0.1 - 2026-07-20

### Fixed

- Enabled fake-IP by default in proxy mode while keeping DNS hijacking disabled. The relay now passes original domains to Clash/sing-box instead of forwarding potentially polluted local DNS results as destination IPs.
- Fixed sites such as YouTube failing when the external proxy depends on domain-based rules.

## v4.0.0 - 2026-07-20

### Breaking changes

- Rebuilt the project as a focused LAN bypass gateway. This is not an in-place compatible v3 upgrade.
- Removed the bundled mihomo engine, subscriptions, nodes, rule sets, GeoIP, scripts, WebUI, live traffic dashboard, device naming, and Windows support.
- Legacy configuration is backed up and requires v4 onboarding again.

### Gateway

- Added an in-process transparent TCP relay with direct, SOCKS5, and HTTP CONNECT egress.
- Added native macOS pf and Linux iptables rule management.
- Added an IPv4 DNS forwarder. v4.0.1 corrects its proxy-mode defaults so external proxy software receives domains without globally intercepting DNS.
- Proxy mode blocks QUIC so browsers fall back to TCP; other UDP remains direct.
- Added detached daemon lifecycle, hot configuration reload, status API, and precise firewall cleanup.

### Proxy configuration

- Added `gateway system-proxy status|on|off`.
- On macOS, the command updates HTTP/HTTPS or SOCKS5 settings through `networksetup` and uses the same endpoint for LAN gateway traffic.
- On Linux, the endpoint configures LAN gateway egress without modifying host desktop proxy settings.
- Proxy nodes and traffic rules remain the responsibility of external Clash, Mihomo, or sing-box software.

### Interface and distribution

- Replaced the live dashboard with a one-level terminal control panel: start/stop, proxy, device settings, and recent logs.
- Kept `gateway update` with a mandatory migration notice and explicit confirmation.
- Limited builds to macOS and Linux on amd64/arm64.
- Rewrote README and operational documentation around low-power Mac mini and small Linux hosts.

<div align="center">

<img src="macos/AppIcon-1024.png" width="92" height="92" alt="LAN Proxy Gateway" />

# LAN Proxy Gateway

**把电脑上已有的代理，优雅共享给手机、电视与游戏主机**

零客户端安装 · 原生 macOS 控制台 & 全平台 Linux CLI · 断网自动兜底 · Clash TUN 原生共存 · 官方 AI Agent Skill

[![Release](https://img.shields.io/github/v/release/Tght1211/lan-proxy-gateway?style=flat-square&color=3ed8c2)](https://github.com/Tght1211/lan-proxy-gateway/releases/latest)
[![Platform](https://img.shields.io/badge/Platform-macOS%2013%2B%20%7C%20Linux-2b3b61?style=flat-square)](https://github.com/Tght1211/lan-proxy-gateway/releases/latest)
[![Arch](https://img.shields.io/badge/Arch-Apple%20Silicon%20%7C%20Intel%20%7C%20ARM64-1f2937?style=flat-square)](docs/download.md)
[![Go + SwiftUI](https://img.shields.io/badge/Built%20with-Go%20%2B%20SwiftUI-0ea5e9?style=flat-square)](docs/architecture.md)
[![License](https://img.shields.io/github/license/Tght1211/lan-proxy-gateway?style=flat-square)](LICENSE)

[**立即下载最新版**](https://github.com/Tght1211/lan-proxy-gateway/releases/latest) · [**3 分钟快速开箱**](#3-分钟快速开箱) · [**精美界面一览**](#精美界面一览) · [**原理与架构图**](#工作原理与系统架构) · [**交给 AI 自动配置**](#第-4-步不会手动配直接交给-ai-agent) · [**English**](README_EN.md)

<br />

<img src="docs/images/v4.7.2/overview.png" alt="网络总览里的实时流量、出口健康与设备拓扑" width="100%" />

*v4.7.2 macOS 控制台 · 从设备接入、规则匹配到最终出口，在一张拓扑图上查看流量路径。图中使用示例数据。*

</div>

---

## [v4.7.3 更新](docs/releases/v4.7.3.md)

- **HTTP 代理同端口原生支持 Clash 订阅（`/clash.yaml`）。** 无需额外服务，直接在 Clash Verge / Mihomo 中导入 `http://127.0.0.1:<端口>/clash.yaml`（本机免密）或 `http://<用户名>:<密码>@<主机>:<端口>/clash.yaml`（局域网/隧道认证），自动适配请求地址并支持 `?mode=gateway` 全交网关分流与 `?name=` 自定义节点名。
- **macOS 控制台一键复制订阅与凭据。** 在网络总览状态条、设备接入 HTTP/PAC 页、设置与接入向导中新增 Clash 本机/局域网订阅一键复制；开启认证时动态展示当前用户名与密码，并自动在局域网订阅链接中完成 URL 编码拼接。
- **延续 v4.7.2 新版控制台与链式出口能力。** 支持链式出口节点组（`proxy:<组名>`）、13 组内置可选规则预设预览与覆盖检查、放大拓扑与 `⌘K` 快速查找（详见 [v4.7.2 说明](docs/releases/v4.7.2.md)）。

## 30 秒看懂：它能帮你解决什么？

家里有一台跑着 **Clash Verge / Mihomo / sing-box** 的 Mac 或 Linux 电脑，但 **PS5、Switch、Apple TV、电视、手机** 装不了代理软件，或者不想每台设备单独买订阅、折腾配置？

| 痛点场景 | LAN Proxy Gateway 怎么解决 |
|---|---|
| 🎮 **游戏主机 & 电视无法装客户端** | **静态透明网关 / Mac Wi-Fi 热点**一键接管全部流量；PS5 流畅看 YouTube 的同时**完整保留路由器公网 IPv6 Remote Play**，Apple Silicon 自动修复 PF 校验和丢包 |
| 📱 **手机 / 平板不想改网关怕断网** | 内置 **HTTP / PAC 自动代理 + 原生扫码二维码 + `/clash.yaml` 订阅**，不改设备网关与 DNS，仅代理需要分流的流量，支持直接导入 Clash Verge / Mihomo，Mac 休眠或关机不影响手机正常上网 |
| 🛡️ **上游代理挂了全家断网 / 开 TUN 冲突** | **端到端健康探测 + 自动切直连兜底**（上游挂了不断网，恢复自动回切）；Mac 常开 **Clash Verge / Mihomo TUN 模式**时自动将网关 Fake-IP 避让至 `198.19.0.0/16`，零配置原生共存 |
| 🧠 **不想手写几百条分流规则** | **直连优先 + 自动学习**：未配置域名先直连，直连不通且代理可达自动记住精确域名规则；支持按设备一键强走代理 / 直连 / 拒绝 |
| 🤖 **纯小白不会配置或不会排障** | 附带官方 **AI Agent Skill（`lan-proxy-gateway-skill.zip`）**，丢给 Claude / Codex / Antigravity 等本机 Agent，直接用自然语言完成诊断、配置与分流 |

> 本项目是**局域网代理网关与控制台**，复用你电脑上已有的 HTTP / SOCKS5 上游代理，**不提供节点或订阅**。

---

## 工作原理与系统架构

### 1. 全链路接入与转发架构

一台 Mac / Linux 主机同时承载 **透明网关（PF / iptables）**、**Fake-IP 分流 DNS**、**HTTP / PAC 显式代理** 与 **规则自学习引擎**，手机、主机和电视无需安装任何客户端即可接入：

```mermaid
flowchart LR
    subgraph LAN["局域网终端（无需安装客户端）"]
        PS5["PS5 / Switch / Apple TV"]
        Phone["iPhone / Android / iPad"]
        PC["其他电脑 / 浏览器"]
    end

    subgraph INGRESS["三种接入模式（按需选择）"]
        M1["静态透明网关<br/>PF / iptables 透明拦截"]
        M2["HTTP / PAC / Clash 订阅<br/>:17894 + PAC 二维码 + /clash.yaml"]
        M3["macOS Wi-Fi 热点<br/>互联网共享 bridge100 接管"]
    end

    subgraph CORE["LAN Proxy Gateway 核心 (Go Daemon)"]
        DNS["Fake-IP 分流 DNS (:1053)<br/>检测宿主机 TUN 自动避让至 198.19/16"]
        RULE["规则引擎 + 自学习<br/>设备策略优先 · 精确域名首条命中"]
        HEALTH["端到端健康监测与熔断<br/>独立探测代理/直连 · 故障自动切直连"]
        UI["macOS SwiftUI 控制台 / CLI / Agent API<br/>127.0.0.1:19090 (Bearer Token)"]
    end

    subgraph EGRESS["出口与公网"]
        UP["上游代理 (Clash Verge / Mihomo / sing-box)<br/>支持与宿主机 TUN 模式零配置共存"]
        DIRECT["本机宽带直连 (DIRECT)"]
        IPV6["路由器公网 IPv6 直通<br/>保留 PS5 Remote Play 异地游玩"]
    end

    PS5 --> M1
    PS5 -. "公网 IPv6 不中断" .-> IPV6
    Phone --> M2
    Phone --> M3
    PC --> M2

    M1 --> DNS
    M1 --> RULE
    M2 --> RULE
    M3 --> DNS
    M3 --> RULE

    DNS -. "还原真实域名" .-> RULE
    HEALTH -. "熔断 / 自动恢复" .-> RULE
    UI -. "热重载 / 实时遥测" .-> CORE

    RULE -->|"PROXY"| UP
    RULE -->|"DIRECT / 熔断兜底"| DIRECT
```

### 2. 智能分流、自学习与断网自愈流程

```mermaid
flowchart TD
    REQ["设备发起连接（TCP / HTTP CONNECT）"] --> DEV{"命中设备专属策略?<br/>(src-ip)"}
    DEV -->|"强制代理"| CHK_PROXY
    DEV -->|"强制直连"| GO_DIRECT["走本机直连 DIRECT"]
    DEV -->|"拒绝"| DROP["本机终止 REJECT"]

    DEV -->|"默认分流"| MATCH{"命中域名 / IP 规则?<br/>(含已学习规则)"}
    MATCH -->|"PROXY"| CHK_PROXY{"上游代理健康?<br/>(端到端探测)"}
    MATCH -->|"DIRECT"| GO_DIRECT
    MATCH -->|"REJECT"| DROP

    MATCH -->|"未命中规则"| TRY_DIRECT["先尝试直连<br/>(等待首响应)"]
    TRY_DIRECT -->|"直连正常"| DONE_D["保持直连"]
    TRY_DIRECT -->|"直连超时 / 失败"| TRY_PROXY["自动回退尝试上游代理"]
    TRY_PROXY -->|"代理收到响应"| LEARN["记录证据 -> 达标自动保存<br/>精确域名代理规则"]
    TRY_PROXY -->|"双路均失败"| BACKOFF["不学习 · 延长退避冷却"]

    CHK_PROXY -->|"健康"| GO_PROXY["经上游代理转发"]
    CHK_PROXY -->|"熔断异常"| FAIL_ACT{"代理故障兜底策略<br/>(proxy_fail_action)"}
    FAIL_ACT -->|"direct (默认)"| GO_DIRECT
    FAIL_ACT -->|"reject (防泄漏)"| DROP
    FAIL_ACT -->|"keep-proxy"| GO_PROXY
```

---

## 精美界面一览

下图使用示例数据。按 `⌘1` 到 `⌘5` 切换页面，`⌘K` 搜索功能，`⌘R` 刷新。切页或换主题都会保留规则草稿。

以图中的 GitHub 预设为例，已有的 `github.com` 直连规则会保留。只有 `githubusercontent.com` 和 `githubassets.com` 会加入草稿。点「查看变更」核对后，再点「应用规则」。

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/v4.7.2/rules.png" alt="分流规则 · 检查优先级与草稿变更" /><br />
      <sub>分流规则 · 检查优先级与草稿变更</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/v4.7.2/library.png" alt="内置规则库 · 保留已有出口，只补缺少的域名" /><br />
      <sub>内置规则库 · 保留已有出口，只补缺少的域名</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/v4.7.2/upstreams.png" alt="链式出口 · 切换节点组成员或整组测速" /><br />
      <sub>链式出口 · 切换节点组成员或整组测速</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/v4.7.2/devices.png" alt="设备接入 · 查看单台设备的策略与最近连接" /><br />
      <sub>设备接入 · 查看单台设备的策略与最近连接</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/v4.7.2/connections.png" alt="流量记录 · 按结果、设备和出口筛选" /><br />
      <sub>流量记录 · 按结果、设备和出口筛选</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/v4.7.2/settings.png" alt="设置 · 管理故障策略与接入方式" /><br />
      <sub>设置 · 管理故障策略与接入方式</sub>
    </td>
  </tr>
</table>

<details>
<summary><b>查看真实终端实拍（Nintendo Switch YouTube 解锁 + 手机 Fast.com 测速）</b></summary>
<br />
<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/switch-youtube.jpg" alt="Switch 实拍解锁 YouTube" /><br />
      <sub>Nintendo Switch 无需任何客户端流畅播放 YouTube</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/gateway-phone-fast-test.jpg" alt="手机经网关测速" /><br />
      <sub>手机经 LAN Proxy Gateway 代理实测吞吐</sub>
    </td>
  </tr>
</table>
</details>

---

## 3 分钟快速开箱

### 第 1 步：下载对应安装包

前往 [**GitHub Releases 最新版**](https://github.com/Tght1211/lan-proxy-gateway/releases/latest) 展开 **Assets**，按**运行网关的电脑**选择（手机、PS5、Switch、电视**不需要**下载任何文件）：

| 你的宿主电脑 / 用途 | 下载文件 | 安装方式 |
|---|---|---|
| **Mac 桌面端（强烈推荐）** | **`LANProxyGateway-v版本号-macos-universal.dmg`** | macOS 13+，M 系列 & Intel 通用；打开拖入「应用程序」启动 |
| Mac 仅命令行（M 系列 / Intel） | `gateway-darwin-arm64.tar.gz` / `gateway-darwin-amd64.tar.gz` | 全功能 CLI 核心，无图形界面 |
| Linux（Intel / AMD 64 位） | `gateway-linux-amd64.tar.gz` | 全功能 Linux CLI，见 [Linux 安装指南](docs/download.md#linux) |
| Linux（ARM 64 位，树莓派/开发板） | `gateway-linux-arm64.tar.gz` | 全功能 Linux CLI，先执行 `uname -m` 确认架构 |
| **不想手动配？交给 AI Agent** | **`lan-proxy-gateway-skill.zip`** | 官方 Agent Skill，装进你的 AI Agent 对话即可完成配置 |

---

### 第 2 步：启动核心并配置上游代理（30 秒）

1. 打开 **LAN Proxy Gateway.app**，首次启动核心时按系统提示完成管理员授权。
2. 在 **「网络总览」** 向下滚动到代理出口，点击 **「配置代理源」** 或 **「编辑代理源」**。
   - 填入本机代理软件（如 Clash Verge / Mihomo / sing-box）的协议与端口，例如 `HTTP` 或 `SOCKS5` + `127.0.0.1:7897`。
   - 点击 **「测试代理」**，提示连通正常后点击 **「应用代理」**。
3. **如果你在 Mac 上常开 Clash Verge / Mihomo 的 TUN（虚拟网卡）模式**：**完全不用关 TUN！** `v4.6.2+` 会自动检测宿主机 `utun` 并将本网关的 Fake-IP 网段无感避让至 `198.19.0.0/16`，实现原生共存。

---

### 第 3 步：按设备「三选一」接入

| 接入方式 | 最适合什么设备 | 核心特点 |
|---|---|---|
| **📱 自动代理 PAC / HTTP** | iPhone、Android、iPad、笔记本 | **最省心、零断网风险**：不改网关和 DNS，扫码即用；Mac 休眠/关机不影响手机上网 |
| **🎮 静态透明网关** | PS5、Nintendo Switch、Apple TV、电视 | **全 App 透明接管**：解决 PS5 YouTube 等无视 HTTP 代理的应用；**保留路由器公网 IPv6 Remote Play** |
| **📡 macOS Wi-Fi 热点** | 有线联网的 Mac → 任意设备 | **设备端零参数配置**：连上 Mac 共享的 Wi-Fi 自动获取 IP，即连即用 |

<details open>
<summary><b>方式 A：手机 / 平板 / 电脑 —— 自动代理 PAC 扫码（最推荐）</b></summary>

1. 打开 App **「设备接入 → 自动代理 PAC」**（或 **HTTP 手动代理**），如果提示未开启，点击 **「一键开启服务」**。
2. 用手机扫码复制（或直接抄写）页面显示的 PAC 网址，例如 `http://192.168.12.100:17890/proxy.pac`；如果电脑/客户端使用 **Clash Verge / Mihomo**，也可直接复制页面提供的 **Clash 本机/局域网订阅**（`/clash.yaml`，开启认证时局域网链接自动带入当前账号密码，加 `?mode=gateway` 可全交网关分流）。
3. 在手机 **Wi-Fi 详情 → 配置代理 → 自动** 中粘贴 PAC 网址并保存，或在 Clash 客户端「订阅 → 导入」中粘贴订阅链接即可。
4. 打开浏览器访问网页，在 App **「流量记录」** 中即可看到这台设备的实时连接。

</details>

<details>
<summary><b>方式 B：PS5 / Switch / Apple TV —— 静态透明网关（全 App 接管 + 保留公网 IPv6）</b></summary>

1. 打开 App **「设备接入 → 静态透明网关」**，记下页面显示的 **默认网关 / 路由器**（你的 Mac 局域网 IP）和 **推荐可用静态 IP**。
2. **PS5 设置路径**：`设定 → 网络 → 设定 → 设定互联网连接 → 选中当前网络 → 按 Options 键选择「高级设定」`：
   - **IP 地址**：手动（填同网段未占用 IP，如 `192.168.12.50`）
   - **子网掩码**：`255.255.255.0`（按实际子网填写）
   - **默认网关 & 主 DNS**：均填 Mac 局域网 IP（如 `192.168.12.100`）
   - **备用 DNS**：留 `0.0.0.0`（切勿填公网 DNS 以免绕过分流）
   - **代理服务器**：**不使用**
3. **路由器公网 IPv6 Remote Play**：**无需关闭路由器 IPv6 桥接**，PS5 可同时解锁 YouTube 与异地 IPv6 远程游玩；Apple Silicon Mac 自动处理 PF 校验和问题。
4. Switch / Apple TV / Android 的详细一步步提示在 App「设备接入」页内也可直接点选切换查看。

</details>

<details>
<summary><b>方式 C：有线 Mac 共享 —— Wi-Fi 热点（设备端免配置）</b></summary>

1. 确保 Mac 通过**网线**上网，打开 App **「设备接入 → Wi-Fi 热点 → 设置 Wi-Fi 与连接设备」**。
2. 按向导在 macOS「系统设置 → 通用 → 共享 → 互联网共享」中开启 `以太网 → Wi-Fi`。
3. 回到 App 开启 **「热点流量接管」**，确认状态变为 **「热点接管已开启」**。
4. 手机或游戏机直接连接这个热点（IP、DNS 全自动，代理关闭）即可生效。

</details>

<details>
<summary><b>方式 D：Linux（amd64 / arm64）与 macOS 全平台 CLI 极速开箱</b></summary>

```bash
# 1. 下载并解压对应架构的 gateway-*.tar.gz 后安装到系统路径
sudo install -m 755 gateway /usr/local/bin/gateway

# 2. 首次初始化向导（配置网卡、启动服务、可选安装 systemd / launchd 开机自启）
sudo gateway install

# 3. 设置上游代理 & 代理故障自动切直连兜底
gateway egress proxy --type http --host 127.0.0.1 --port 7897
gateway egress fail-action --action direct

# 4. 查看运行状态与实时遥测快照
gateway status
gateway agent snapshot
```

完整全平台命令见 [命令行参考](docs/commands.md)。

</details>

---

### 第 4 步：不会手动配？直接交给 AI Agent

如果你不想自己查 IP、改规则或排查为什么打不开，本项目内置了完整的官方 **Agent Skill**（不需要额外配置 API Key，直接复用你本机的 Claude Code / Codex / Antigravity 等 AI Agent）：

1. 在 App **「设置 → CLI 与 Agent」** 点击 **「导出 Skill ZIP」**（或从 Release 下载 `lan-proxy-gateway-skill.zip`，CLI 运行 `gateway skill export`）。
2. 把 ZIP 交给你的 AI Agent 安装，然后直接对话：
   - *“帮我检查 LAN Proxy Gateway 状态，把代理故障兜底设为自动切直连，并帮我配好 PS5 静态网关（保留公网 IPv6）。”*
   - *“帮我看下为什么手机通过代理打不开某个网站，并把该域名加入代理规则，保留其他规则不动。”*
   - *“帮我按服务分类整理自动学习记录，把待确认的规则批量采纳。”*

详见 [外部 Agent Skill 文档](docs/agent-skill.md)。

---

## 日常管理与快捷键速查

| 快捷键 / 入口 | 你可以在这里做什么 |
|---|---|
| **`⌘1` 网络总览** | 查看最近一分钟的流量、出口健康和季度用量，放大拓扑或聚焦单台设备 |
| **`⌘2` 配置规则** | 添加服务预设、定位被覆盖的规则、查看变更、管理节点组与自动学习 |
| **`⌘3` 设备接入** | 查看设备的最近连接，切换设备策略，获取静态网关、PAC、HTTP 或热点接入指引 |
| **`⌘4` 流量记录** | 暂停列表，按连接结果、设备和出口筛选，查看首响应耗时或设置域名分流 |
| **`⌘5` 设置** | 管理故障策略、网络诊断、外观、版本更新、CLI 与 Agent、实时日志 |
| **`⌘K`** | 搜索功能，用方向键选择，回车打开 |
| **`⌘R`** | 随时手动刷新全部实时状态与遥测数据 |

---

## 使用前了解这些边界

- 运行网关的 Mac / Linux 主机与上游代理软件需要保持开机运行；关闭 App 窗口不会停止后台核心。
- Wi-Fi 热点和静态透明网关是两种互斥的透明接管模式；HTTP / PAC 可与任意一种同时开启。
- 透明代理主要面向 IPv4 TCP（支持保留路由器公网 IPv6 不中断）；HTTP / PAC 仅覆盖遵循系统代理设置的应用。游戏语音等通用 UDP 不保证改变 NAT 类型。
- 流量统计仅统计经过本网关转发的字节数，不等同于设备全部流量或机场服务商账单。当前暂不支持 Windows / OpenWrt 宿主。

---

## 完整文档与开发

| 面向用户 | 面向进阶与开发者 |
|---|---|
| [完整图文使用手册](docs/user-guide.md) | [全平台 CLI 命令参考](docs/commands.md) |
| [安装包选择与 Linux 安装](docs/download.md) | [系统架构与原理](docs/architecture.md) |
| [常见问题按症状排查 (FAQ)](docs/faq.md) | [外部 AI Agent Skill](docs/agent-skill.md) |
| [PS5 接入](docs/ps5-setup.md) · [Switch](docs/switch-setup.md) · [手机](docs/phone-setup.md) · [Apple TV](docs/appletv-setup.md) | [App 参考与源码构建](docs/app.md#build) · [更新日志](CHANGELOG.md) |

<div align="center">

如果这个项目帮你省下了买软路由或给全家设备逐台折腾代理的时间，欢迎点一个 **Star** 支持！

[MIT License](LICENSE)

</div>

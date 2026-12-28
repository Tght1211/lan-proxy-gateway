<div align="center">

<img src="macos/AppIcon-1024.png" width="92" height="92" alt="LAN Proxy Gateway" />

# LAN Proxy Gateway

**Share your computer's existing proxy cleanly with phones, TVs, and game consoles**

Zero Client Apps · Native macOS Console & Cross-Platform Linux CLI · End-to-End Outage Failover · Clash TUN Coexistence · Official AI Agent Skill

[![Release](https://img.shields.io/github/v/release/Tght1211/lan-proxy-gateway?style=flat-square&color=3ed8c2)](https://github.com/Tght1211/lan-proxy-gateway/releases/latest)
[![Platform](https://img.shields.io/badge/Platform-macOS%2013%2B%20%7C%20Linux-2b3b61?style=flat-square)](https://github.com/Tght1211/lan-proxy-gateway/releases/latest)
[![Arch](https://img.shields.io/badge/Arch-Apple%20Silicon%20%7C%20Intel%20%7C%20ARM64-1f2937?style=flat-square)](docs/download.md)
[![Go + SwiftUI](https://img.shields.io/badge/Built%20with-Go%20%2B%20SwiftUI-0ea5e9?style=flat-square)](docs/architecture.md)
[![License](https://img.shields.io/github/license/Tght1211/lan-proxy-gateway?style=flat-square)](LICENSE)

[**Download Latest**](https://github.com/Tght1211/lan-proxy-gateway/releases/latest) · [**3-Minute Quick Start**](#3-minute-quick-start) · [**UI Showcase**](#interface-showcase) · [**Architecture**](#how-it-works--architecture) · [**AI Agent Skill**](#step-4-prefer-hands-off-setup-use-the-ai-agent-skill) · [**简体中文**](README.md)

<br />

<img src="docs/images/v4.7.2/overview.png" alt="Network overview with traffic trends, exit health and topology" width="100%" />

*The v4.7.2 macOS console with sample traffic. Follow a device through the gateway to its exit.*

</div>

---

## What's new in [v4.7.3](docs/releases/v4.7.3.md)

- **Native Clash / Mihomo subscription endpoint (`/clash.yaml`).** Served on the same HTTP proxy port with zero extra daemons: import `http://127.0.0.1:<port>/clash.yaml` locally (passwordless when loopback bypass is enabled) or `http://<user>:<pass>@<host>:<port>/clash.yaml` across your LAN or TCP tunnel. Supports `?mode=rule` (default), `?mode=gateway` (delegate all routing to the gateway), and `?name=<node>`.
- **One-click copy & dynamic credential display in macOS Console.** Copy local and LAN Clash subscription URLs straight from the Overview status strip, Device Access HTTP/PAC cards, Settings, and Onboarding sheet. When Basic auth is enabled, the UI dynamically displays the configured username/password and URL-encodes them into the LAN subscription link without ever exposing passwords in `status --json` or agent snapshots.
- **Builds on the v4.7.2 console & chained upstream groups.** Manage multi-service `proxy:<group>` exits, preview 13 optional rule presets before applying, and jump anywhere with `⌘K` ([v4.7.2 notes](docs/releases/v4.7.2.md)).

## Why LAN Proxy Gateway?

Already running **Clash Verge, Mihomo, or sing-box** on a Mac or Linux machine, and want your **PS5, Switch, Apple TV, TV, or phone** to share it cleanly without installing client apps on every device?

| Scenario | How LAN Proxy Gateway Solves It |
|---|---|
| 🎮 **Consoles & TVs without proxy clients** | **Static Transparent Gateway** or **macOS Wi-Fi Hotspot** covers all IPv4 TCP apps transparently. PS5 streams YouTube smoothly while **keeping router public IPv6 Remote Play intact**; Apple Silicon PF checksum offloading is handled automatically |
| 📱 **Phones & laptops with zero outage risk** | Built-in **HTTP / PAC proxy + native QR code + `/clash.yaml` subscription**: scan on your phone or import directly into Clash Verge / Mihomo without changing gateway or DNS. Other devices never lose internet if your Mac sleeps |
| 🛡️ **Outage failover & Clash TUN coexistence** | **End-to-end health probing** automatically fails over to direct internet when upstream drops and recovers automatically. When **Clash Verge / Mihomo TUN** is active on the host, the gateway auto-shifts its Fake-IP range to `198.19.0.0/16` for seamless zero-config coexistence |
| 🧠 **Zero manual rule maintenance** | **Direct-first automatic learning**: unmatched domains try direct first, fall back to proxy when unreachable, and learn exact-domain proxy rules automatically — plus inline per-device policy overrides |
| 🤖 **Beginner-friendly AI control** | Ships with an official **AI Agent Skill (`lan-proxy-gateway-skill.zip`)**: hand it to Claude Code, Codex, or Antigravity to diagnose, configure, and manage routing conversationally |

> This project shares an **existing** HTTP / SOCKS5 proxy on your host computer. It does **not** provide proxy nodes or subscriptions.

---

## How It Works & Architecture

### 1. End-to-End Access & Forwarding Architecture

A single Mac or Linux host runs the Go daemon handling **transparent interception (PF / iptables)**, **Fake-IP DNS**, **explicit HTTP / PAC proxy**, and **auto-learning routing**, while client devices stay completely untouched:

```mermaid
flowchart LR
    subgraph LAN["LAN Devices (Zero Client Apps)"]
        PS5["PS5 / Switch / Apple TV"]
        Phone["iPhone / Android / iPad"]
        PC["Laptops / Browsers"]
    end

    subgraph INGRESS["3 Access Modes (Pick What Fits)"]
        M1["Static Transparent Gateway<br/>PF / iptables Redirect"]
        M2["HTTP / PAC / Clash Sub<br/>:17894 + PAC QR + /clash.yaml"]
        M3["macOS Wi-Fi Hotspot<br/>Internet Sharing bridge100"]
    end

    subgraph CORE["LAN Proxy Gateway Core (Go Daemon)"]
        DNS["Fake-IP Split DNS (:1053)<br/>Auto-shifts to 198.19/16 on Host TUN"]
        RULE["Rule Engine + Auto-Learning<br/>Device Policy First · Ordered Rules"]
        HEALTH["End-to-End Health & Failover<br/>Independent Proxy/Direct Probes"]
        UI["macOS SwiftUI App / CLI / Agent API<br/>127.0.0.1:19090 (Bearer Token)"]
    end

    subgraph EGRESS["Egress & Internet"]
        UP["Upstream Proxy (Clash Verge / Mihomo / sing-box)<br/>Zero-Config Host TUN Coexistence"]
        DIRECT["Host Broadband Direct (DIRECT)"]
        IPV6["Router Public IPv6 Pass-Through<br/>Preserves PS5 Remote Play"]
    end

    PS5 --> M1
    PS5 -. "Public IPv6 Untouched" .-> IPV6
    Phone --> M2
    Phone --> M3
    PC --> M2

    M1 --> DNS
    M1 --> RULE
    M2 --> RULE
    M3 --> DNS
    M3 --> RULE

    DNS -. "Domain Recovery" .-> RULE
    HEALTH -. "Failover / Auto-Recovery" .-> RULE
    UI -. "Hot Reload / Telemetry" .-> CORE

    RULE -->|"PROXY"| UP
    RULE -->|"DIRECT / Failover"| DIRECT
```

### 2. Smart Routing, Auto-Learning & Failover Flow

```mermaid
flowchart TD
    REQ["Client Connection (TCP / HTTP CONNECT)"] --> DEV{"Device Override?<br/>(src-ip)"}
    DEV -->|"Force Proxy"| CHK_PROXY
    DEV -->|"Force Direct"| GO_DIRECT["Forward via DIRECT"]
    DEV -->|"Reject"| DROP["Terminate Locally (REJECT)"]

    DEV -->|"Default Routing"| MATCH{"Domain / IP Rule Match?<br/>(Manual + Learned)"}
    MATCH -->|"PROXY"| CHK_PROXY{"Upstream Proxy Healthy?<br/>(End-to-End Probe)"}
    MATCH -->|"DIRECT"| GO_DIRECT
    MATCH -->|"REJECT"| DROP

    MATCH -->|"No Rule Match"| TRY_DIRECT["Try Direct First<br/>(Wait for First Response)"]
    TRY_DIRECT -->|"Responds"| DONE_D["Stay Direct"]
    TRY_DIRECT -->|"Timeout / Failure"| TRY_PROXY["Auto-Retry via Proxy"]
    TRY_PROXY -->|"Proxy Responds"| LEARN["Record Evidence -> Auto-Save<br/>Exact-Domain Proxy Rule"]
    TRY_PROXY -->|"Both Failed"| BACKOFF["Do Not Learn · Cooldown Backoff"]

    CHK_PROXY -->|"Healthy"| GO_PROXY["Forward via Upstream Proxy"]
    CHK_PROXY -->|"Outage Detected"| FAIL_ACT{"Failover Policy<br/>(proxy_fail_action)"}
    FAIL_ACT -->|"direct (default)"| GO_DIRECT
    FAIL_ACT -->|"reject (fail-closed)"| DROP
    FAIL_ACT -->|"keep-proxy"| GO_PROXY
```

---

## Interface Showcase

These screenshots use sample data. Press `⌘1` through `⌘5` to switch pages, `⌘K` to search and `⌘R` to refresh. Rule drafts survive page and theme changes.

In the GitHub example, an existing direct rule for `github.com` stays in place. Only `githubusercontent.com` and `githubassets.com` enter the draft. Review the changes and apply the rules when ready.

<table>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/v4.7.2/rules.png" alt="Rules · Check priority and review changes" /><br />
      <sub>Rules · Check priority and review changes</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/v4.7.2/library.png" alt="Preset library · Preview skipped and new domains" /><br />
      <sub>Preset library · Preview skipped and new domains</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/v4.7.2/upstreams.png" alt="Upstream groups · Choose a member or test the group" /><br />
      <sub>Upstream groups · Choose a member or test the group</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/v4.7.2/devices.png" alt="Devices · Check policy and recent connections" /><br />
      <sub>Devices · Check policy and recent connections</sub>
    </td>
  </tr>
  <tr>
    <td width="50%" align="center">
      <img src="docs/images/v4.7.2/connections.png" alt="Connections · Filter by result, device and exit" /><br />
      <sub>Connections · Filter by result, device and exit</sub>
    </td>
    <td width="50%" align="center">
      <img src="docs/images/v4.7.2/settings.png" alt="Settings · Configure failover and local access" /><br />
      <sub>Settings · Configure failover and local access</sub>
    </td>
  </tr>
</table>

---

## 3-Minute Quick Start

### Step 1: Download for Your Gateway Host

Open [**GitHub Releases (Latest)**](https://github.com/Tght1211/lan-proxy-gateway/releases/latest) and expand **Assets**. Pick the package for the **computer running the gateway** (phones, PS5, Switch, and TVs install nothing):

| Host / Purpose | Download | How to Install |
|---|---|---|
| **macOS Desktop App (Recommended)** | **`LANProxyGateway-vVERSION-macos-universal.dmg`** | macOS 13+; universal Apple Silicon & Intel. Drag into Applications |
| macOS CLI Only (Apple Silicon / Intel) | `gateway-darwin-arm64.tar.gz` / `gateway-darwin-amd64.tar.gz` | Full CLI core without GUI |
| Linux (x86_64 / amd64) | `gateway-linux-amd64.tar.gz` | Full Linux CLI; see [Linux install guide](docs/download.md#linux) |
| Linux (ARM64 / Raspberry Pi) | `gateway-linux-arm64.tar.gz` | Full Linux CLI; verify architecture with `uname -m` |
| **Hands-Off AI Setup** | **`lan-proxy-gateway-skill.zip`** | Official Agent Skill for Claude Code / Codex / Antigravity |

---

### Step 2: Configure Your Upstream Proxy (30 seconds)

1. Launch **LAN Proxy Gateway.app** and complete the administrator prompt on first core start.
2. In **Overview (`⌘1`)**, scroll to the proxy exit, click **Configure Proxy Source** or **Edit Proxy Source** and enter your local proxy (Clash Verge / Mihomo / sing-box), e.g., `HTTP` or `SOCKS5` at `127.0.0.1:7897`.
3. Click **Test Proxy**, then **Apply**.
4. **Using Clash Verge / Mihomo TUN mode on your Mac?** Keep it **ON** — `v4.6.2+` automatically detects the host `utun` interface and shifts its runtime Fake-IP range to `198.19.0.0/16` with zero extra configuration.

---

### Step 3: Connect Your Devices (Pick One Mode)

<details open>
<summary><b>Option A: Phones / Tablets / Laptops — PAC QR Code (Recommended)</b></summary>

1. Open **Device Access (`⌘3`) → Automatic PAC** (or **HTTP Manual Proxy**), and click **Enable Service** if not already listening.
2. Scan the QR code (or copy `http://192.168.12.100:17890/proxy.pac`). For **Clash Verge / Mihomo** clients, copy the ready-to-import **Local / LAN Clash Subscription** URL (`/clash.yaml`; LAN links automatically embed the active credentials when Basic auth is enabled, and `?mode=gateway` delegates all routing to the gateway).
3. On iOS / Android / macOS / Windows, set Wi-Fi Proxy to **Auto** and paste the PAC URL—or paste the `/clash.yaml` URL into Clash's **Profiles → Import**. Zero changes to IP/gateway/DNS, and zero outage risk if your Mac sleeps.

</details>

<details>
<summary><b>Option B: PS5 / Switch / Apple TV — Static Transparent Gateway (Preserves Public IPv6)</b></summary>

1. Open **Device Access (`⌘3`) → Static Transparent Gateway** and note your Mac's LAN IP.
2. On **PS5**: `Settings → Network → Settings → Set Up Internet Connection → press Options → Advanced Settings`:
   - **IP Address**: Manual (unused IP in your LAN subnet) · **Subnet Mask**: `255.255.255.0`
   - **Default Gateway & Primary DNS**: your Mac's LAN IP · **Secondary DNS**: `0.0.0.0`
   - **Proxy Server**: **Do Not Use**
3. **Router Public IPv6 Remote Play**: Leave your router's IPv6 bridge **enabled** — transparent IPv4 routing handles YouTube/stores while public IPv6 Remote Play keeps working untouched.

</details>

<details>
<summary><b>Option C: Ethernet Mac — Wi-Fi Hotspot (Zero Client Config)</b></summary>

1. With your Mac connected over Ethernet, open **Device Access → Wi-Fi Hotspot** and follow the wizard to enable macOS Internet Sharing (`Ethernet → Wi-Fi`).
2. Enable **Hotspot Takeover** in the app and connect your phone/console to that Wi-Fi with automatic IP/DNS and proxy off.

</details>

<details>
<summary><b>Option D: Cross-Platform Linux & macOS CLI Quick Start</b></summary>

```bash
sudo install -m 755 gateway /usr/local/bin/gateway
sudo gateway install
gateway egress proxy --type http --host 127.0.0.1 --port 7897
gateway egress fail-action --action direct
gateway status
gateway agent snapshot
```

See [CLI Reference](docs/commands.md) for all commands.

</details>

---

### Step 4: Prefer Hands-Off Setup? Use the AI Agent Skill

Export **`lan-proxy-gateway-skill.zip`** from **Settings → CLI & Agent** (or download from Releases), install it into your local AI agent (Claude Code, Codex, Antigravity, etc.), and ask in plain language:
- *"Inspect my LAN Proxy Gateway status, configure proxy outage failover to direct, and help me set up my PS5 while preserving public IPv6."*
- *"Check why this domain failed from my phone and add an exact proxy rule without disturbing existing rules."*

See [Agent Skill Guide](docs/agent-skill.md).

---

## Scope & Notes

- Keep the gateway host and upstream proxy software running. Closing the app window does not stop the background daemon.
- Wi-Fi Hotspot and Static Transparent Gateway are mutually exclusive transparent modes; HTTP / PAC can run alongside either.
- Primarily handles IPv4 TCP (leaving public IPv6 pass-through intact). HTTP/PAC covers proxy-aware apps only; generic game UDP / NAT type changes are not guaranteed.
- Traffic counters reflect data forwarded by this gateway only. Windows and OpenWrt hosts are currently unsupported.

---

## Documentation

[Documentation Index](docs/README.md) · [Illustrated Manual (Chinese)](docs/user-guide.md) · [Downloads & Linux Install](docs/download.md) · [CLI Reference](docs/commands.md) · [Agent Skill](docs/agent-skill.md) · [App Reference & Building](docs/app.md#build) · [Troubleshooting FAQ](docs/faq.md) · [Architecture](docs/architecture.md) · [Changelog](CHANGELOG.md)

[MIT License](LICENSE)

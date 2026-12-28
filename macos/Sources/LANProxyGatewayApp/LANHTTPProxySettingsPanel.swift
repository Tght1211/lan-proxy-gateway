import AppKit
import SwiftUI

struct LANHTTPProxySettingsPanel: View {
    @EnvironmentObject private var model: AppModel
    @State private var enabled = false
    @State private var port = "17894"
    @State private var auth = "none"
    @State private var username = ""
    @State private var password = ""
    @State private var passwordSet = false
    @State private var authBypassIPs = ""
    @State private var loaded = false
    @State private var saving = false
    @State private var result = ""

    private var address: String { model.status?.gateway.localIP ?? "--" }
    private var valid: Bool {
        guard let number = Int(port), (1...65535).contains(number) else { return false }
        return auth == "none" || (!username.isEmpty && !username.contains(":") && (!password.isEmpty || passwordSet))
    }
    private var guardDetailText: String {
        if !model.isLocalSystemProxyGuardEnabled {
            return "已关闭：被其他代理软件修改系统代理时仅提示告警，不会自动覆盖。"
        }
        if let lp = model.localSystemProxy, let count = lp.reappliedCount, count > 0 {
            let ext = lp.lastOverwrittenBy?.nonEmpty ?? "外部程序"
            return "每 15 秒检测一次系统代理是否指向 127.0.0.1:\(model.localSystemProxyPortText)；已自动恢复 \(count) 次（上次外部变更：\(ext)）。"
        }
        return "每 15 秒检测一次系统代理是否仍指向 127.0.0.1:\(model.localSystemProxyPortText)，防止被其他代理软件抢占失效。"
    }

    private var runtimeText: String {
        guard model.status?.httpProxy?.enabled == true else { return "未开启" }
        guard model.isRunning else { return "已配置，启动核心后生效" }
        if let active = model.stats?.httpProxy, active != model.status?.httpProxy {
            return "配置尚未生效，请检查端口和运行日志"
        }
        if model.stats?.components?.contains(where: { $0.name == "http-proxy" && $0.running }) == true {
            return "正在监听"
        }
        return "等待核心应用配置；如持续未就绪，请检查日志或更新核心"
    }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("局域网 HTTP 代理").sectionLabel()
                    Spacer()
                    Text(runtimeText).font(.caption).foregroundStyle(Theme.muted)
                }
                Text("其他设备在 Wi-Fi 或浏览器中填写本机地址和端口，即可使用当前网关出口，无需修改设备的网关或 DNS。支持 HTTP 和 HTTPS；仅使用系统或应用代理的流量会经过这里。")
                    .font(.caption).foregroundStyle(Theme.muted)
                SettingsRow(title: "启用代理服务", detail: "使用当前直连 / VPN 代理出口及分流规则") {
                    Toggle("启用", isOn: $enabled).labelsHidden().toggleStyle(.switch)
                }
                SettingsRow(
                    title: "本机系统代理（默认开启）",
                    detail: model.isLocalSystemProxyEnabled
                        ? "已开启：macOS 系统 HTTP/HTTPS 代理正指向 127.0.0.1:\(model.localSystemProxyPortText)（网关停止时自动还原）"
                        : "一键将本机 macOS 系统代理指向 127.0.0.1:\(model.localSystemProxyPortText)，不修改上游出口；若开启账号认证会自动对 127.0.0.1 免密"
                ) {
                    if model.isTogglingLocalSystemProxy {
                        ProgressView().controlSize(.small)
                    } else {
                        Toggle("本机系统代理", isOn: Binding(
                            get: { model.isLocalSystemProxyEnabled },
                            set: { next in Task { await model.setLocalSystemProxy(next) } }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(model.isBusy || (!model.isRunning && !model.isLocalSystemProxyEnabled))
                    }
                }
                SettingsRow(
                    title: "系统代理定时守卫",
                    detail: guardDetailText
                ) {
                    Toggle("系统代理守卫", isOn: Binding(
                        get: { model.isLocalSystemProxyGuardEnabled },
                        set: { next in Task { await model.setLocalSystemProxyGuard(next) } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .disabled(model.isTogglingLocalSystemProxy || model.isBusy || !model.isConfigured)
                }
                if let conflict = model.localSystemProxyConflict, !model.isLocalSystemProxyEnabled {
                    Text("检测到当前系统代理正由外部程序接管（\(conflict)）。开启上方开关会切换为本网关 :\(model.localSystemProxyPortText)；为避免被上游客户端（如 Clash Verge）覆写，建议先关闭上游客户端自身的「系统代理」开关。")
                        .font(.caption).foregroundStyle(Theme.yellow)
                }
                SettingsRow(title: "服务器地址", detail: address) {
                    CopyButton(value: address, label: "服务器地址", compact: false)
                }
                SettingsRow(title: "HTTP 代理端口", detail: "客户端的 HTTP 与 HTTPS 代理填写同一端口") {
                    TextField("17894", text: $port).textFieldStyle(StudioFieldStyle()).frame(width: 140)
                }
                if let saved = model.status?.httpProxy, saved.enabled {
                    SettingsRow(title: "自动代理 PAC", detail: "http://\(address):\(saved.port)/proxy.pac") {
                        CopyButton(value: "http://\(address):\(saved.port)/proxy.pac", label: "PAC 网址", compact: false)
                    }
                    let links = model.clashSubscriptionLinks ?? ClashSubscriptionLinks.build(
                        httpProxy: saved,
                        lanAddress: address,
                        password: model.httpProxyPassword
                    )
                    SettingsRow(title: "Clash 订阅（本机）", detail: links.localURL) {
                        CopyButton(value: links.localURL, label: "Clash 本机订阅", compact: false)
                    }
                    let clashLANURL = links.lanURL ?? "http://\(address):\(saved.port)/clash.yaml"
                    SettingsRow(
                        title: "Clash 订阅（局域网）",
                        detail: links.credentialsEmbeddedInLAN
                            ? "\(clashLANURL)（已自动带入当前认证账号与密码；可选 ?mode=gateway 全交网关分流）"
                            : (saved.auth == "basic"
                                ? "\(clashLANURL)（认证已开启，请在网址中填入已设置的用户名和密码；可选 ?mode=gateway 全交网关分流）"
                                : "\(clashLANURL)（可选 ?mode=gateway 全交网关分流）")
                    ) {
                        CopyButton(value: clashLANURL, label: "Clash 局域网订阅", compact: false)
                    }
                }
                SettingsRow(title: "认证方式", detail: "这是局域网设备的接入凭据，与上游 VPN 代理账号独立") {
                    Picker("认证", selection: $auth) {
                        Text("无需认证").tag("none")
                        Text("用户名和密码").tag("basic")
                    }.labelsHidden().frame(width: 190)
                }
                if auth == "basic" {
                    SettingsRow(title: "用户名", detail: "客户端代理认证用户名") {
                        TextField("用户名", text: $username).textFieldStyle(StudioFieldStyle()).frame(width: 220)
                    }
                    SettingsRow(title: "密码", detail: passwordSet ? "已设置；留空保留原密码" : "请输入接入密码") {
                        SecureField(passwordSet ? "留空保留原密码" : "密码", text: $password)
                            .textFieldStyle(StudioFieldStyle()).frame(width: 220)
                    }
                }
                if auth == "basic" {
                    SettingsRow(title: "免密来源 IP", detail: "仅这些来源免密，其他设备仍需密码。多个 IP 用逗号或空格分隔；留空关闭免密。") {
                        TextField("例如 127.0.0.1, 192.168.1.50", text: $authBypassIPs)
                            .textFieldStyle(StudioFieldStyle()).frame(width: 280)
                    }
                    Text("本机免密可填写 127.0.0.1，并关闭系统 HTTP / HTTPS 代理的密码选项。按实际连接来源判断；经本机隧道转发的访问也可能显示为 127.0.0.1。")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
                if model.status?.egress == "direct" {
                    Text("当前出口为直连。要共享 VPN，请先在网络总览中将出口切换到本机 VPN 的 HTTP/SOCKS5 代理。")
                        .font(.caption).foregroundStyle(Theme.yellow)
                }
                HStack {
                    Text(result).font(.caption).foregroundStyle(Theme.muted)
                    Spacer()
                    Button(saving ? "保存中…" : "保存代理设置") { save() }
                        .buttonStyle(ActionButtonStyle(tint: Theme.cyan))
                        .disabled(!valid || saving || !model.isConfigured)
                }
            }
            .disabled(saving)
        }
        .onAppear { load() }
        .onChange(of: model.status?.httpProxy) { _ in if !loaded { load() } }
    }

    private func load() {
        guard let current = model.status?.httpProxy else { return }
        enabled = current.enabled
        port = String(current.port)
        auth = current.auth
        username = current.username
        passwordSet = current.passwordSet
        authBypassIPs = (current.authBypassIPs ?? []).joined(separator: ", ")
        loaded = true
    }

    private func save() {
        guard let port = Int(port), valid else { return }
        saving = true
        result = ""
        Task {
            defer { saving = false }
            do {
                result = try await model.client.setLANHTTPProxy(
                    enabled: enabled, port: port, auth: auth, username: username,
                    password: password.isEmpty && passwordSet ? nil : password,
                    authBypassIPs: authBypassIPs.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "，" }).map(String.init)
                )
                password = ""
                await model.refresh(silent: true)
                load()
            } catch {
                result = "保存失败：\(error.localizedDescription)"
            }
        }
    }
}

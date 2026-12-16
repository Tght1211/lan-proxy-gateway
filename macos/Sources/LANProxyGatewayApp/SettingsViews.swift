import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var logFilter = ""
    @State private var logLevel = "ALL"
    @State private var paused = false
    @State private var frozenLog = ""

    private var displayedLogLines: [String] {
        let source = paused ? frozenLog : model.logText
        let lines = source.components(separatedBy: .newlines)
        return lines.filter { line in
            guard !line.isEmpty else { return false }
            let levelMatches: Bool = {
                switch logLevel {
                case "ERROR":
                    return line.localizedCaseInsensitiveContains("error")
                        || line.localizedCaseInsensitiveContains("fatal")
                        || line.localizedCaseInsensitiveContains("fail")
                        || line.localizedCaseInsensitiveContains("panic")
                case "WARN":
                    return line.localizedCaseInsensitiveContains("warn")
                        || line.localizedCaseInsensitiveContains("error")
                        || line.localizedCaseInsensitiveContains("fatal")
                        || line.localizedCaseInsensitiveContains("fail")
                default:
                    return true
                }
            }()
            guard levelMatches else { return false }
            guard !logFilter.isEmpty else { return true }
            return line.localizedCaseInsensitiveContains(logFilter)
        }
    }

    @State private var followsTail = true

    var body: some View {
        HStack(spacing: 0) {
            WorkspaceRail(section: .settings, selection: $model.settingsCategory)
            if model.settingsCategory == "logs" {
                logsFullHeightView
                    .padding(.top, 18)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 22)
            } else {
                ScrollPage {
                    settingsHeading
                    switch model.settingsCategory {
                    case "features":
                        featuresSection
                    case "diagnostics":
                        diagnosticsSection
                    case "general":
                        generalSection
                    case "updates":
                        updatesSection
                    default:
                        agentSection
                    }
                }.id(model.settingsCategory)
            }
        }
        .task {
            model.updateServiceStatus()
            if model.settingsCategory == "logs" { model.reloadLog() }
            await model.refreshHotspot()
        }
        .onChange(of: model.settingsCategory) { value in
            if value == "updates", model.updateStatus == nil { model.checkForUpdates() }
            if value == "logs" { model.reloadLog() }
        }
    }

    private var settingsHeading: some View {
        let target = ConsoleDestination.all.first { $0.section == .settings && $0.tab == model.settingsCategory }
        return WorkspaceTitle(title: target?.title ?? "设置", detail: "") {
            switch model.settingsCategory {
            case "features":
                StudioTag(text: model.status == nil ? "未读取配置" : model.status?.accessMode == "hotspot" ? "Wi-Fi 热点" : "局域网旁路由")
            case "general":
                StudioTag(text: Theme.palette.name)
            case "agent":
                Text("命令行与自动化工具").foregroundStyle(Theme.muted)
            case "logs":
                StudioTag(text: paused ? "已暂停" : "跟踪日志", tint: paused ? Theme.yellow : Theme.cyan)
            default: EmptyView()
            }
        }
    }

    private var featuresSection: some View {
        Group {
            Panel(accent: Theme.cyan) {
                HStack(spacing: 14) {
                    Image(systemName: "shield.lefthalf.filled").font(.system(size: 24)).foregroundStyle(Theme.cyan)
                        .frame(width: 48, height: 48).background(Theme.soft, in: RoundedRectangle(cornerRadius: 14))
                    SettingsRow(title: "主代理不可用时", detail: "全局故障策略，切换后立即生效") {
                        StudioSelect(
                            title: "代理故障兜底策略",
                            selection: Binding(
                                get: { model.proxyFailAction },
                                set: { action in Task { await model.setProxyFailAction(action) } }
                            ),
                            options: [
                                ("direct", "自动切换直连"),
                                ("reject", "拒绝连接（防止直连泄漏）"),
                                ("keep-proxy", "保持代理（不自动回退）")
                            ]
                        )
                        .frame(width: 225)
                        .disabled(model.isBusy || !model.isConfigured)
                    }
                }
            }
            Panel {
                Label("网关接入", systemImage: "network").font(.headline).foregroundStyle(Theme.cyan)
                SettingsRow(title: "热点流量接管", detail: model.hotspotControlDetail) {
                    Toggle("热点流量接管", isOn: Binding(get: { model.hotspot?.enabled == true }, set: { enabled in
                        Task { await model.configureHotspot(enabled ? "enable" : "disable") }
                    })).labelsHidden().toggleStyle(.switch).disabled(model.isBusy || model.hotspotOperation != nil || !model.isConfigured)
                }
                Divider()
                SettingsRow(title: "静态网关接入", detail: "局域网入口：\(model.status?.gateway.localIP ?? "—")") {
                    Button(model.status?.accessMode == "hotspot" ? "切换到局域网接管" : "正在使用局域网接管") {
                        Task { await model.configureHotspot("use-lan") }
                    }.disabled(model.status?.accessMode != "hotspot" || model.isBusy)
                }
                Text("热点和静态网关共用转发模式。两种模式都支持同时开启 HTTP / PAC。")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            LANHTTPProxySettingsPanel()
        }
    }

    private var diagnosticsSection: some View {
        Group {
            Panel(accent: model.isProxyDown ? Theme.coral : Theme.lime) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        NetworkGlobalHealthSummary().frame(maxWidth: 370)
                        Spacer()
                        Button {
                            Task { await model.refresh(silent: false) }
                        } label: {
                            Label("重新检查", systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(StudioButtonStyle())
                        .disabled(model.isBusy)

                        Button {
                            model.copyToClipboard(model.buildDiagnosticReport(), label: "完整诊断报告")
                        } label: {
                            Label("复制诊断报告", systemImage: "doc.on.clipboard")
                        }
                        .buttonStyle(ActionButtonStyle(tint: Theme.cyan))
                    }

                    let st = model.status
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                        diagTile(
                            title: "IP 转发",
                            value: st?.gateway.ipForward == true ? "已开启" : "未开启",
                            ok: st?.gateway.ipForward == true
                        )
                        diagTile(
                            title: "代理出口",
                            value: model.isProxyDown ? model.snapshot.policy.label : (st?.egress == "direct" ? "直连模式" : model.isProxyHealthy.map { $0 ? "探测正常" : "探测失败" } ?? "待检测"),
                            ok: model.isProxyHealthy
                        )
                        diagTile(
                            title: "DNS 分流",
                            value: st?.dns.enabled == true ? ":\(st?.dns.port ?? 1053)\(st?.dns.fakeIP == true ? " · FakeIP" : "")" : "未开启",
                            ok: st?.dns.enabled == true
                        )
                        diagTile(
                            title: "QUIC 拦截",
                            value: st?.quicBlock == true ? "已开启" : "已关闭",
                            ok: st?.quicBlock == true
                        )
                    }

                    if let components = model.stats?.components, !components.isEmpty {
                        Divider()
                        VStack(alignment: .leading, spacing: 8) {
                            Text("核心子组件状态").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            StatusChipFlowLayout(spacing: 8, rowSpacing: 6) {
                                ForEach(components) { comp in
                                    let healthy = comp.running && comp.crashes == 0
                                    let tint = comp.running ? (comp.crashes > 0 ? Theme.yellow : Theme.lime) : Theme.coral
                                    HStack(spacing: 6) {
                                        Circle().fill(tint).frame(width: 6, height: 6)
                                        Text(comp.name).font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                        Text(comp.running ? (comp.crashes > 0 ? "重启 \(comp.crashes) 次" : "正常") : "已停止")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(healthy ? Theme.muted : tint)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(tint.opacity(0.08))
                                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(tint.opacity(0.3), lineWidth: 0.8))
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                }
                            }
                        }
                    }

                    if let tun = model.stats?.hostTUN, tun.detected {
                        Divider()
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.cyan)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("已启用宿主机 TUN 共存兼容（\(tun.interface ?? "utun")）")
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(tun.autoShifted
                                     ? "检测到宿主机 TUN 占用 \(tun.conflictingRange ?? "198.18.0.0/16")，已自动将本网关 Fake-IP 网段切换至 \(tun.effectiveFakeIPRange ?? "198.19.0.0/16")，避免与 Clash Verge / Mihomo TUN 冲突。本机直连流量也会按宿主机 TUN 规则转发。"
                                     : "检测到宿主机运行中开启了 TUN，已自动启用 Fake-IP 上游反查与透传兼容；重启核心后可进一步切换至独立 Fake-IP 网段。")
                                    .font(.caption)
                                    .foregroundStyle(Theme.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(11)
                        .background(Theme.cyan.opacity(0.08))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.cyan.opacity(0.3), lineWidth: 0.8))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    if let eh = model.stats?.egressHealth, (!eh.actions.isEmpty || !eh.failureStats.isEmpty) {
                        Divider()
                        if !eh.actions.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("最近熔断 / 恢复事件").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                                ForEach(eh.actions.suffix(5).reversed()) { action in
                                    HStack(spacing: 8) {
                                        Text(action.at.formatted(date: .omitted, time: .standard))
                                            .font(.system(size: 11, design: .monospaced))
                                            .foregroundStyle(Theme.muted)
                                        Text(action.text).font(.caption)
                                    }
                                }
                            }
                        }
                        if !eh.failureStats.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("近期直连异常").font(.headline)
                                    Spacer()
                                    Text("按目标汇总，最多 6 项").font(.caption).foregroundStyle(Theme.muted)
                                }
                                Text("出口探测正常时，个别目标仍可能超时。可复制地址到「流量记录」搜索。")
                                    .font(.caption).foregroundStyle(Theme.muted)
                                ForEach(Array(eh.failureStats.prefix(6))) { stat in
                                    HStack(spacing: 8) {
                                        Circle().fill(stat.alerting ? Theme.coral : Theme.yellow).frame(width: 6, height: 6)
                                        Text(stat.device).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted)
                                        Text(stat.host).font(.system(size: 11.5, design: .monospaced))
                                            .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(stat.host)
                                        CopyButton(value: stat.host, label: "目标地址")
                                        if let date = stat.lastAt {
                                            Text(date.formatted(date: .omitted, time: .standard))
                                                .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                                                .help(date.formatted())
                                        }
                                        Spacer()
                                        Text(stat.reason).font(.caption2).foregroundStyle(Theme.muted).lineLimit(1)
                                        Text("\(stat.count) 次").font(.system(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Theme.yellow)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            NATDiagPanel()
        }
    }

    private func diagTile(title: String, value: String, ok: Bool?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Circle().fill(ok.map { $0 ? Theme.lime : Theme.yellow } ?? Theme.muted).frame(width: 6, height: 6)
                Text(title).font(.caption).foregroundStyle(Theme.muted)
            }
            Text(value)
                .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(ok == false ? Theme.yellow : Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised)
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusSmall).stroke(Theme.border, lineWidth: Theme.borderWidth))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall))
    }

    private var generalSection: some View {
        Group {
            ThemeSelectorPanel()
            Panel {
                SettingsRow(title: "开机自启", detail: model.serviceStatus) {
                    Toggle("开机自启", isOn: Binding(get: { model.isServiceInstalled }, set: { model.setServiceEnabled($0) }))
                        .labelsHidden().toggleStyle(.switch).disabled(model.isBusy)
                }
                Divider()
                SettingsRow(title: "流光色系", detail: "流光随真实连接自动播放；系统减少动态效果时显示静态结果。慢响应为黄色，错误为红色。") {
                    NetworkFlowPalettePicker()
                }
                Divider()
                SettingsRow(title: "配置文件", detail: model.status?.configFile ?? "尚未初始化") {
                    if let path = model.status?.configFile {
                        Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                    }
                }
                Divider()
                SettingsRow(title: "开源项目", detail: "github.com/Tght1211/lan-proxy-gateway") {
                    Link("GitHub ↗", destination: URL(string: "https://github.com/Tght1211/lan-proxy-gateway")!)
                }
            }
        }
    }

    private var updatesSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            Panel(accent: Theme.cyan) {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 16) {
                        GatewayArtwork().frame(width: 148, height: 104)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Text("LAN Proxy Gateway")
                                    .font(.system(size: 18, weight: .bold))
                                Text(model.buildVersion.value.map { "v\($0)" } ?? "开发版")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Theme.cyan)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2.5)
                                    .background(Theme.soft)
                                    .clipShape(Capsule())
                                if model.updateAvailable {
                                    Text("有可用更新")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(Theme.lime)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2.5)
                                        .background(Theme.lime.opacity(0.14))
                                        .clipShape(Capsule())
                                }
                            }
                            Text(model.updateStatus ?? model.buildVersion.detail)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.muted)
                        }

                        Spacer(minLength: 12)

                        HStack(spacing: 8) {
                            Button(model.isCheckingUpdate ? "检查中…" : "检查更新") { model.checkForUpdates() }
                                .buttonStyle(StudioButtonStyle())
                                .disabled(model.isCheckingUpdate || model.isUpdatingApp)
                            if model.isUpdatingApp {
                                Button(model.isInstallingAppUpdate ? "安装中…" : "取消更新") { model.cancelAppUpdate() }
                                    .buttonStyle(StudioButtonStyle())
                                    .disabled(model.isInstallingAppUpdate)
                            } else if model.updateAvailable {
                                Button("下载并安装更新") { model.installAppUpdate() }
                                    .buttonStyle(StudioButtonStyle(primary: true))
                                    .disabled(!model.canInstallAppUpdate || model.isBusy)
                            }
                        }
                    }

                    if model.isUpdatingApp {
                        if let progress = model.updateProgress {
                            HStack(spacing: 10) {
                                ProgressView(value: progress)
                                Text("\(Int(progress * 100))%")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(Theme.muted)
                            }
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }

                    Text(model.appUpdateHelp)
                        .font(.caption)
                        .foregroundStyle(Theme.muted)

                    if model.coreUpdatePending {
                        Divider()
                        SettingsRow(title: "新版核心已随 App 下载", detail: model.isRunning ? "启用时会短暂中断设备连接，配置和规则保留。" : "安装到命令行和后台服务使用的位置。") {
                            Button(model.isRunning ? "更新并重启核心" : "更新核心") { model.applyUpdatedCore() }
                                .buttonStyle(StudioButtonStyle(primary: true))
                                .disabled(model.isBusy || model.isUpdatingApp)
                        }
                    }
                }
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
                Panel(padding: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "cpu").foregroundStyle(Theme.cyan)
                            Text("后台核心引擎").font(.system(size: 13, weight: .semibold))
                        }
                        Text(model.snapshot.summary + (model.stats?.schemaVersion.map { " · Schema v\($0)" } ?? ""))
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(model.isRunning ? Theme.lime : Theme.muted)
                        Text("/usr/local/bin/gateway")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Button(model.isRunning ? "重启核心服务" : "启动核心服务") {
                            if model.isRunning { model.restart() } else { model.initializeAndStart() }
                        }
                        .buttonStyle(StudioButtonStyle())
                        .disabled(model.isBusy)
                    }
                    .frame(minHeight: 118, alignment: .topLeading)
                }

                Panel(padding: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "doc.text.magnifyingglass").foregroundStyle(Theme.lime)
                            Text("配置与日志目录").font(.system(size: 13, weight: .semibold))
                        }
                        Text(model.status?.configFile ?? "尚未初始化")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                        HStack(spacing: 8) {
                            if let path = model.status?.configFile {
                                Button("配置位置") {
                                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                }
                                .buttonStyle(StudioButtonStyle())
                            }
                            Button("日志文件") { model.revealLog() }
                                .buttonStyle(StudioButtonStyle())
                                .disabled(model.status?.logFile == nil)
                        }
                    }
                    .frame(minHeight: 118, alignment: .topLeading)
                }

                Panel(padding: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.yellow)
                            Text("安全校验与开源").font(.system(size: 13, weight: .semibold))
                        }
                        Text("自动校验安装包 SHA-256 摘要，更新失败自动回滚，保留全部规则与设备备注。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Link("访问 GitHub Releases ↗", destination: URL(string: "https://github.com/Tght1211/lan-proxy-gateway/releases")!)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.cyan)
                    }
                    .frame(minHeight: 118, alignment: .topLeading)
                }
            }
        }
    }

    private var agentSection: some View {
        Group {
            Panel(accent: Theme.upload) {
                HStack(spacing: 16) {
                    Image(systemName: "terminal.fill").font(.system(size: 32)).foregroundStyle(Theme.upload)
                    SettingsRow(title: "命令行工具", detail: "/usr/local/bin/gateway") {
                        Button(model.isInstallingCLI ? "安装中…" : "安装 CLI") { model.installCLI() }.disabled(model.isInstallingCLI)
                    }
                }
                if model.cliNeedsCoreRestart {
                    SettingsRow(title: "新版核心已安装", detail: "重启后使用新版；已连接设备会短暂断网") {
                        Button("重启核心") { model.restartForNewCLI() }.disabled(model.isBusy)
                    }
                }
            }
            AgentSkillSettingsPanel()
        }
    }

    private var logsFullHeightView: some View {
        let lines = displayedLogLines
        let visibleText = lines.joined(separator: "\n")
        return VStack(alignment: .leading, spacing: 18) {
            settingsHeading
            logConsole(lines: lines, visibleText: visibleText)
        }
    }

    private func logConsole(lines: [String], visibleText: String) -> some View {
        Panel(fillHeight: true, padding: 16, accent: Theme.blue) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ConsoleSearch(placeholder: "在日志中查找", text: $logFilter)
                        .frame(maxWidth: 340)
                    logLevelChip("ALL", "全部", Theme.cyan)
                    logLevelChip("WARN", "警告及以上", Theme.yellow)
                    logLevelChip("ERROR", "错误", Theme.coral)
                    Spacer()
                    Toggle("跟随最新", isOn: $followsTail).toggleStyle(.checkbox)
                    Button(paused ? "继续更新" : "暂停更新") {
                        if !paused { frozenLog = model.logText }
                        paused.toggle()
                    }.buttonStyle(StudioButtonStyle(primary: paused))
                }
                HStack(spacing: 12) {
                    Image(systemName: "terminal.fill").foregroundStyle(Theme.cyan)
                    Text(model.status?.logFile ?? "等待日志地址")
                        .font(.caption.monospaced()).foregroundStyle(Theme.muted)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        .help(model.status?.logFile ?? "")
                    Spacer()
                    Text("\(lines.count) 行\(paused ? " · 已暂停" : "")")
                        .font(.caption.monospacedDigit()).foregroundStyle(paused ? Theme.yellow : Theme.muted)
                    Button("刷新") { model.reloadLog() }.disabled(paused)
                    CopyButton(value: visibleText, label: "当前可见日志", compact: false)
                    Button("在访达中显示") { model.revealLog() }.disabled(model.status?.logFile == nil)
                }
                Divider()
                if lines.isEmpty {
                    VStack(spacing: 12) {
                        if logLevel != "ALL" || !logFilter.isEmpty {
                            EmptyTelemetry(icon: "magnifyingglass", text: "没有匹配的日志")
                            Button("清除筛选") { logFilter = ""; logLevel = "ALL" }
                        } else {
                            EmptyTelemetry(icon: "text.alignleft", text: "暂时没有日志")
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    LiveLogView(text: visibleText, followsTail: followsTail && !paused)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func logLevelChip(_ id: String, _ title: String, _ tint: Color) -> some View {
        let active = logLevel == id
        return Button(title) { logLevel = id }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: active ? .semibold : .regular))
            .foregroundStyle(active ? tint : Theme.muted)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(active ? tint.opacity(0.14) : Theme.panelRaised)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? tint.opacity(0.45) : Theme.border, lineWidth: 0.8))
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

struct LiveLogView: View {
    let text: String
    var followsTail = true
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    private let bottomID = "log-bottom"

    var body: some View {
        // Two-axis ScrollViews center content narrower than the viewport;
        // pin the log block to at least viewport width, leading-aligned.
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView([.horizontal, .vertical], showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(text)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color.primary.opacity(0.82))
                            .textSelection(.enabled)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: true, vertical: true)
                        Color.clear.frame(height: 1).id(bottomID)
                    }
                    .frame(minWidth: geo.size.width, alignment: .topLeading)
                }
                .onAppear { if followsTail { scrollToBottom(proxy, animated: false) } }
                .onChange(of: followsTail) { if $0 { scrollToBottom(proxy, animated: false) } }
                .onChange(of: text) { _ in if followsTail { scrollToBottom(proxy, animated: !reducedMotion) } }
            }
        }
        .frame(minHeight: 240, maxHeight: .infinity)
        .clipped()
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy, animated: Bool) {
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeOut(duration: 0.22)) { proxy.scrollTo(bottomID, anchor: .bottomLeading) }
            } else {
                proxy.scrollTo(bottomID, anchor: .bottomLeading)
            }
        }
    }
}

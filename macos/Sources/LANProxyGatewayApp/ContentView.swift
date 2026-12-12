import AppKit
import SwiftUI

private struct NetworkPageActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var networkPageActive: Bool {
        get { self[NetworkPageActiveKey.self] }
        set { self[NetworkPageActiveKey.self] = newValue }
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var pageCache = AppSectionCache()
    @State private var hoveredSection: AppSection?

    var body: some View {
        // Swap the palette before subviews evaluate; .id forces a full rebuild
        // so every cached view picks up the new colors.
        Theme.palette = ThemePalette.named(model.themeID)
        return mainView
            .id(model.themeID)
            .fontDesign(Theme.palette.fontDesign)
            .preferredColorScheme(Theme.palette.isDark ? .dark : .light)
    }

    private var mainView: some View {
        Group {
            classicView
        }
        .tint(Theme.cyan)
        .foregroundStyle(Theme.text)
        .buttonStyle(StudioButtonStyle())
        .alert("操作失败", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("关闭", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "未知错误") }
        .overlay(alignment: .bottom) {
            if let notice = model.notice { NoticeBar(text: notice).padding(.bottom, 18) }
        }
    }

    private var classicView: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            VStack(spacing: 0) {
                TopBar()
                if model.coreUpgradeRecommended {
                    CoreCompatibilityBar()
                }
                if model.isProxyDown || !model.crashedComponents.isEmpty {
                    EgressHealthBanner()
                }
                if model.shouldShowLocalProxyConflictBanner {
                    LocalProxyConflictBanner()
                }
                detail
            }
            .background(Theme.canvasBackground)
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Brand header
            HStack(spacing: 11) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Theme.cyan, Theme.cyan.opacity(0.65)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .shadow(color: Theme.cyan.opacity(0.32), radius: 8, y: 3)
                    StudioIcon("point.3.connected.trianglepath.dotted")
                        .frame(width: 19, height: 19)
                        .foregroundStyle(Theme.canvas)
                }
                .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 3) {
                    Text("LAN Proxy")
                        .font(.system(size: 15, weight: .bold))
                        .tracking(-0.3)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Text("Gateway")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                        Text(sidebarVersionBadge)
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.cyan)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Theme.soft)
                            .clipShape(Capsule())
                            .help("完整版本：v\(model.appVersion)")
                    }
                }
            }
            .padding(.horizontal, 6)
            .padding(.top, 26)
            .padding(.bottom, 16)

            if model.isConfigured {
                let isHotspot = model.status?.accessMode == "hotspot"
                HStack(spacing: 6) {
                    Image(systemName: isHotspot ? "wifi" : "network")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Theme.cyan)
                    Text(isHotspot ? "Wi-Fi 热点模式" : "局域网旁路由")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Theme.text.opacity(0.9))
                    Spacer(minLength: 0)
                    if model.status?.httpProxy?.enabled == true {
                        Text("PAC")
                            .font(.system(size: 9, weight: .bold, design: .monospaced))
                            .foregroundStyle(Theme.lime)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(Theme.lime.opacity(0.14))
                            .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Theme.panel.opacity(0.75))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Theme.border.opacity(0.75), lineWidth: 0.8))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .padding(.horizontal, 4)
                .padding(.bottom, 18)
            }

            Text("导航")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Theme.muted.opacity(0.8))
                .padding(.horizontal, 10)
                .padding(.bottom, 6)

            VStack(spacing: 4) {
                ForEach(Array(AppSection.allCases.enumerated()), id: \.element.id) { idx, section in
                    let selected = model.selectedSection == section
                    let hovered = hoveredSection == section
                    Button {
                        if !selected { model.selectedSection = section }
                    } label: {
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(selected ? Theme.cyan : .clear)
                                .frame(width: 3, height: 16)
                            StudioIcon(section.systemImage)
                                .frame(width: 17, height: 17)
                                .foregroundStyle(selected ? Theme.cyan : (hovered ? Theme.text : Theme.muted))
                            Text(section.rawValue)
                                .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                .foregroundStyle(selected ? Theme.text : (hovered ? Theme.text.opacity(0.9) : Theme.muted))
                            Spacer(minLength: 4)
                            sidebarBadge(for: section)
                        }
                        .padding(.leading, 6)
                        .padding(.trailing, 10)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(selected ? Theme.soft : (hovered ? Theme.panelRaised.opacity(0.65) : .clear))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .stroke(selected ? Theme.cyan.opacity(0.32) : .clear, lineWidth: 0.8)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isOver in
                        hoveredSection = isOver ? section : (hoveredSection == section ? nil : hoveredSection)
                    }
                    .help("\(section.rawValue) (⌘\(idx + 1))")
                    .accessibilityAddTraits(selected ? [.isSelected] : [])
                }
            }
            Spacer()

            // Footer live gateway card
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    ZStack {
                        Circle()
                            .fill(sidebarStatusColor.opacity(0.28))
                            .frame(width: 13, height: 13)
                        Circle()
                            .fill(sidebarStatusColor)
                            .frame(width: 7, height: 7)
                    }
                    Text(sidebarStatusText)
                        .font(.system(size: 11.5, weight: .semibold))
                    Spacer(minLength: 0)
                    if let uptime = model.stats?.uptimeSec, model.isRunning {
                        Text(compactUptime(uptime))
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Theme.panelRaised)
                            .clipShape(Capsule())
                    }
                }
                if let ip = model.status?.gateway.localIP.nonEmpty {
                    HStack(spacing: 4) {
                        Text(ip)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(Theme.text.opacity(0.85))
                        Spacer(minLength: 0)
                        CopyButton(value: ip, label: "网关 IP")
                    }
                } else {
                    Text("等待网络检测")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                }
                if model.isConfigured {
                    Divider().overlay(Theme.border.opacity(0.6))
                    HStack(spacing: 6) {
                        Circle()
                            .fill(model.isLocalSystemProxyEnabled ? Theme.cyan : (model.localSystemProxyConflict != nil ? Theme.yellow : Theme.muted.opacity(0.5)))
                            .frame(width: 6, height: 6)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("本机系统代理")
                                .font(.system(size: 11, weight: .medium))
                            Text(model.isLocalSystemProxyEnabled
                                 ? "127.0.0.1:\(model.localSystemProxyPortText)"
                                 : (model.localSystemProxyConflict != nil ? "外部接管" : "未开启"))
                                .font(.system(size: 9.5, design: .monospaced))
                                .foregroundStyle(model.localSystemProxyConflict != nil && !model.isLocalSystemProxyEnabled ? Theme.yellow : Theme.muted)
                        }
                        Spacer(minLength: 4)
                        if model.isTogglingLocalSystemProxy {
                            ProgressView().controlSize(.mini)
                        } else {
                            Toggle("", isOn: Binding(
                                get: { model.isLocalSystemProxyEnabled },
                                set: { next in Task { await model.setLocalSystemProxy(next) } }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .disabled(model.isBusy || (!model.isRunning && !model.isLocalSystemProxyEnabled))
                        }
                    }
                    .help(model.isLocalSystemProxyEnabled
                          ? "本机 HTTP/HTTPS 系统代理已指向 127.0.0.1:\(model.localSystemProxyPortText)，点击关闭"
                          : (model.localSystemProxyConflict.map { "当前系统代理正指向 \($0)；开启将切换为本网关 127.0.0.1:\(model.localSystemProxyPortText)" }
                             ?? "一键将本机 macOS 系统代理指向本网关 127.0.0.1:\(model.localSystemProxyPortText)（不修改上游出口）"))
                }
                Divider().overlay(Theme.border.opacity(0.6))
                HStack(spacing: 6) {
                    Button {
                        if model.isRunning { model.restart() } else { model.initializeAndStart() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: model.isRunning ? "arrow.triangle.2.circlepath" : "play.fill")
                                .font(.system(size: 10))
                            Text(model.isRunning ? "重启" : "启动")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .background(Theme.panelRaised)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.isBusy)

                    if model.isRunning {
                        Button {
                            model.stop()
                        } label: {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(Theme.coral)
                                .frame(width: 28, height: 24)
                                .background(Theme.coral.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(model.isBusy)
                        .help("停止核心服务")
                    }
                }
            }
            .padding(11)
            .background(Theme.panel.opacity(0.9))
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .stroke(sidebarStatusColor.opacity(model.isRunning ? 0.35 : 0.2), lineWidth: 0.9)
            )
            .shadow(color: Color.black.opacity(Theme.shadowOpacity * 0.6), radius: 8, y: 2)
            .padding(.bottom, 14)
        }
        .padding(.horizontal, 12)
        .background(Theme.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle().fill(Theme.border.opacity(0.55)).frame(width: 0.8)
        }
        .navigationSplitViewColumnWidth(min: 204, ideal: 214, max: 238)
    }

    private var sidebarVersionBadge: String {
        let raw = model.appVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = raw.hasPrefix("v") ? String(raw.dropFirst()) : raw
        if stripped.isEmpty || stripped == "dev" { return "dev" }
        let parts = stripped.split(separator: "-")
        if parts.count >= 3, let base = parts.first, Int(parts[1]) != nil, parts[2].hasPrefix("g") {
            return "v\(base)+\(parts[1])"
        }
        if let base = parts.first, parts.count > 1 {
            return "v\(base)"
        }
        return "v\(stripped)"
    }

    private var sidebarStatusColor: Color {
        if !model.isRunning { return Theme.muted }
        if model.isProxyDown || !model.crashedComponents.isEmpty { return Theme.coral }
        return Theme.lime
    }

    private var sidebarStatusText: String {
        if !model.isRunning { return "网关已停止" }
        if model.isProxyDown { return "已降级直连" }
        if !model.crashedComponents.isEmpty { return "组件异常" }
        return "网关运行中"
    }

    @ViewBuilder
    private func sidebarBadge(for section: AppSection) -> some View {
        switch section {
        case .overview:
            if model.isProxyDown || !model.crashedComponents.isEmpty {
                Circle().fill(Theme.coral).frame(width: 7, height: 7)
            }
        case .rules:
            if model.pendingLearningCount > 0 {
                Text("\(model.pendingLearningCount)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.yellow)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.yellow.opacity(0.16))
                    .clipShape(Capsule())
            }
        case .devices:
            if model.activeDeviceCount > 0 {
                Text("\(model.activeDeviceCount)")
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Theme.panelRaised.opacity(0.85))
                    .clipShape(Capsule())
            }
        default:
            EmptyView()
        }
    }

    private func compactUptime(_ seconds: Int64) -> String {
        if seconds < 60 { return "\(seconds)s" }
        let mins = seconds / 60
        if mins < 60 { return "\(mins)m" }
        let hours = mins / 60
        if hours < 24 { return "\(hours)h" }
        return "\(hours / 24)d"
    }

    private var detail: some View {
        let selected = model.selectedSection ?? .overview
        return ZStack(alignment: .top) {
            ForEach(pageCache.sections(including: selected)) { section in
                NetworkSectionPage(section: section)
                    .environment(\.networkPageActive, section == selected)
                    .transaction { $0.animation = nil }
                    .opacity(section == selected ? 1 : 0)
                    .zIndex(section == selected ? 1 : 0)
                    .allowsHitTesting(section == selected)
                    .accessibilityHidden(section != selected)
                    .animation(reducedMotion ? nil : .easeOut(duration: 0.12), value: selected)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .onAppear { pageCache.visit(selected) }
        .onChange(of: selected) { pageCache.visit($0) }
    }
}

private struct NetworkSectionPage: View {
    let section: AppSection

    @ViewBuilder var body: some View {
        switch section {
        case .overview: NetworkOverviewView()
        case .rules: NetworkRulesView()
        case .devices: NetworkDevicesView()
        case .connections: ConnectionsView()
        case .settings: SettingsView()
        }
    }
}

struct CoreCompatibilityBar: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill").foregroundStyle(Theme.yellow)
            Text("检测到较早版本的核心服务，部分实时数据不可用。")
                .font(.system(size: 12, weight: .medium))
            Spacer()
            Button("使用当前核心重启") { model.restart() }
                .buttonStyle(ActionButtonStyle(tint: Theme.yellow))
                .disabled(model.isBusy)
        }
        .padding(.horizontal, 20)
        .frame(height: 44)
        .background(Theme.yellow.opacity(0.09))
        .overlay(alignment: .bottom) { Divider().overlay(Theme.border) }
    }
}

struct EgressHealthBanner: View {
    @EnvironmentObject private var model: AppModel
    @State private var showTimeline = false
    @State private var testing = false

    private var failActionLabel: String {
        switch model.proxyFailAction {
        case "reject": return "故障时拒绝连接（防直连泄漏）"
        case "keep-proxy": return "保持代理（不自动回退）"
        default: return "已自动切换直连兜底"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.coral)
            VStack(alignment: .leading, spacing: 2) {
                if model.isProxyDown {
                    Text("上游代理健康探测异常 · \(failActionLabel)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text)
                } else {
                    let names = model.crashedComponents.map(\.name).joined(separator: "、")
                    Text("核心子组件异常：\(names)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }
                if let last = model.stats?.egressHealth?.actions.last?.text {
                    Text(last)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let actions = model.stats?.egressHealth?.actions, !actions.isEmpty {
                Button("事件记录") { showTimeline = true }
                    .font(.system(size: 11, weight: .medium))
                    .popover(isPresented: $showTimeline, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("出口熔断与恢复记录").font(.system(size: 13, weight: .semibold))
                            ForEach(actions.suffix(8).reversed()) { item in
                                HStack(alignment: .top, spacing: 8) {
                                    Text(item.at.formatted(date: .omitted, time: .standard))
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Theme.muted)
                                    Text(item.text).font(.system(size: 11))
                                }
                            }
                        }
                        .padding(14)
                        .frame(width: 360)
                    }
            }
            Menu {
                Button("故障时自动切换直连（推荐）") { Task { await model.setProxyFailAction("direct") } }
                Button("故障时拒绝连接（防直连泄漏）") { Task { await model.setProxyFailAction("reject") } }
                Button("保持代理（不自动回退）") { Task { await model.setProxyFailAction("keep-proxy") } }
            } label: {
                Text("兜底策略")
                    .font(.system(size: 11, weight: .medium))
            }
            .disabled(model.isBusy)

            Button(testing ? "检测中..." : "复测代理") {
                testing = true
                Task {
                    let res = await model.testProxyAsync()
                    testing = false
                    if res.ok { model.showNotice(res.message) } else { model.errorMessage = res.message }
                    await model.refresh(silent: true)
                }
            }
            .font(.system(size: 11, weight: .medium))
            .disabled(testing || model.isBusy)
        }
        .padding(.horizontal, 22).padding(.vertical, 10)
        .background(Theme.coral.opacity(0.11))
        .overlay(alignment: .bottom) { Divider().overlay(Theme.coral.opacity(0.35)) }
    }
}

struct LocalProxyConflictBanner: View {
    @EnvironmentObject private var model: AppModel

    private var headline: String {
        if model.isLocalProxyCoreOutdated {
            return "后台核心版本较旧，需要重启更新以启用本机系统代理与定时守卫"
        }
        let lp = model.localSystemProxy
        let portText = model.localSystemProxyPortText
        if lp?.repeatedConflict == true {
            let ext = lp?.lastOverwrittenBy?.nonEmpty ?? "其他代理软件"
            let count = lp?.reappliedCount ?? 0
            return "检测到外部代理（\(ext)）正反复抢占本机系统代理，守卫已自动恢复 \(count) 次"
        }
        if let conflict = model.localSystemProxyConflict {
            return "本机系统代理已被外部程序修改为 \(conflict)，未指向本网关 :\(portText)"
        }
        return "本机系统代理当前未生效（预期指向 127.0.0.1:\(portText)）"
    }

    private var subtitle: String {
        if model.isLocalProxyCoreOutdated {
            return "点击右侧「更新并重启核心」即可自动切换为新版核心并开启 127.0.0.1:\(model.localSystemProxyPortText) 系统代理与定时守卫。"
        }
        if model.localSystemProxy?.repeatedConflict == true {
            return "建议关闭上游客户端（如 Clash Verge）自身的「系统代理」开关，只保留它的本地监听端口作为本网关上游出口。"
        }
        return "浏览器流量当前不会经过本网关分流；可点击右侧一键恢复，或在设置中开启「系统代理定时守卫」。"
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: model.isLocalProxyCoreOutdated ? "arrow.triangle.2.circlepath.circle.fill" : "shield.slash.fill")
                .foregroundStyle(Theme.yellow)
            VStack(alignment: .leading, spacing: 2) {
                Text(headline)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if model.isLocalProxyCoreOutdated {
                Button("更新并重启核心") {
                    model.restart()
                }
                .buttonStyle(ActionButtonStyle(tint: Theme.yellow))
                .font(.system(size: 11, weight: .semibold))
                .disabled(model.isBusy)
            } else {
                Button("关闭本机接管") {
                    Task { await model.setLocalSystemProxy(false) }
                }
                .font(.system(size: 11, weight: .medium))
                .disabled(model.isTogglingLocalSystemProxy || model.isBusy)

                Button(model.isTogglingLocalSystemProxy ? "恢复中..." : "立即恢复 :\(model.localSystemProxyPortText)") {
                    Task { await model.setLocalSystemProxy(true) }
                }
                .buttonStyle(ActionButtonStyle(tint: Theme.yellow))
                .font(.system(size: 11, weight: .semibold))
                .disabled(model.isTogglingLocalSystemProxy || model.isBusy)
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 10)
        .background(Theme.yellow.opacity(0.11))
        .overlay(alignment: .bottom) { Divider().overlay(Theme.yellow.opacity(0.35)) }
    }
}

struct TopBar: View {
    @EnvironmentObject private var model: AppModel
    @State private var proxySheet = false
    @State private var directSheet = false

    private var proxyDotColor: Color {
        guard let healthy = model.isProxyHealthy else { return Theme.muted }
        return healthy ? Theme.lime : Theme.coral
    }

    private var directDotColor: Color {
        guard let healthy = model.isDirectHealthy else { return model.isRunning ? Theme.lime : Theme.muted }
        return healthy ? Theme.lime : Theme.coral
    }

    private var sectionSubtitle: String {
        switch model.selectedSection ?? .overview {
        case .overview: return "全局网络状态、流量航路与出口健康"
        case .rules: return "分流规则优先级与自动学习策略"
        case .devices: return "多终端接入配置、PAC 二维码与设备策略"
        case .connections: return "实时连接监控、响应延迟与单域名快捷分流"
        case .settings: return "接入参数、网络诊断体检与运行日志"
        }
    }

    private var latestTraffic: TrafficPoint? {
        model.stats?.relay.traffic.last
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.selectedSection?.rawValue ?? "网络总览")
                    .font(.system(size: 22, weight: .bold))
                    .tracking(-0.5)
                Text(sectionSubtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 12)
            if model.isBusy { ProgressView().controlSize(.small) }

            if model.isRunning, let pt = latestTraffic {
                HStack(spacing: 10) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.cyan)
                        Text(speed(pt.down)).font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    }
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.yellow)
                        Text(speed(pt.up)).font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    }
                }
                .padding(.horizontal, 11)
                .frame(height: 32)
                .background(Theme.panel)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.border.opacity(0.85), lineWidth: 0.8))
                .help("当前实时下载 / 上传吞吐速度")
            }

            HStack(spacing: 12) {
                if model.status?.proxy?.isEmpty == false {
                    let proxyMS = model.stats?.health(for: "proxy")?.latencyMS
                    Button { proxySheet = true } label: {
                        HStack(spacing: 6) {
                            Circle().fill(proxyDotColor).frame(width: 7, height: 7)
                            Text(model.isProxyDown ? "代理(降级)" : "代理")
                                .foregroundStyle(model.isProxyDown ? Theme.coral : Theme.text)
                            if !model.isProxyDown, let ms = proxyMS, ms > 0 {
                                Text("\(Int(ms.rounded()))ms")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                    }.buttonStyle(.plain)
                }
                Divider().frame(height: 14)
                let directMS = model.stats?.health(for: "direct")?.latencyMS
                Button { directSheet = true } label: {
                    HStack(spacing: 6) {
                        Circle().fill(directDotColor).frame(width: 7, height: 7)
                        Text("直连")
                        if let ms = directMS, ms > 0 {
                            Text("\(Int(ms.rounded()))ms")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(Theme.muted)
                        }
                    }
                }.buttonStyle(.plain)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 12)
            .frame(height: 32)
            .background(Theme.panel)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.border.opacity(0.85), lineWidth: 0.8))

            Button {
                Task { await model.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 32, height: 32)
                    .background(Theme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.border.opacity(0.85), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.text)
            .disabled(model.isBusy)
            .help("刷新状态 (⌘R)")

            Menu {
                Button("刷新状态 (⌘R)") { Task { await model.refresh() } }
                Button("复制诊断报告") { model.copyToClipboard(model.buildDiagnosticReport(), label: "诊断报告") }
                Divider()
                if model.isRunning {
                    Button("重启核心") { model.restart() }
                    Button("停止核心", role: .destructive) { model.stop() }
                } else {
                    Button("启动核心") { model.initializeAndStart() }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .frame(width: 32, height: 32)
                    .background(Theme.panel)
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Theme.border.opacity(0.85), lineWidth: 0.8))
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("核心操作")
        }
        .padding(.horizontal, 22)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(Color.clear)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border.opacity(0.45)).frame(height: 0.7)
        }
        .sheet(isPresented: $proxySheet) { NetworkSheetContent(destination: .proxy) }
        .sheet(isPresented: $directSheet) { NetworkSheetContent(destination: .direct) }
    }
}

// Layout rule: every content page either uses ScrollPage (scrollable, panels
// stack freely) or is a full-height page where ONLY flexible views (Table,
// TextEditor) absorb remaining space. Fixed-height stacks that can outgrow
// the window overflow-center and shove the whole split view off screen.
struct ScrollPage<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) { content }
                .padding(22)
                .frame(maxWidth: .infinity)
        }
    }
}

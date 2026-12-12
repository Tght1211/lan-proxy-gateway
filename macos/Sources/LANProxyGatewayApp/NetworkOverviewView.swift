import SwiftUI
import Charts

struct NetworkOverviewView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.networkPageActive) private var isActive
    @State private var sheet: NetworkSheet?
    @State private var trafficSummary = NetworkTrafficSummary(rows: nil)
    private func refreshTraffic(_ stats: RuntimeStats?) {
        guard isActive else { return }
        trafficSummary = NetworkTrafficSummary(rows: stats?.usageHistory)
    }
    var body: some View {
        GeometryReader { viewport in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    if !model.isConfigured || !model.isRunning {
                        coreStoppedCard
                    }
                    bentoSummary(width: max(0, viewport.size.width - 44))
                    if model.isRunning {
                        runtimeStatusStrip
                    }
                    NetworkTopologyView { sheet = $0 }
                    NetworkExitsView(availableWidth: max(0, viewport.size.width - 44))
                }.padding(22).frame(maxWidth: .infinity)
            }
        }
        .sheet(item: $sheet) { NetworkSheetContent(destination: $0).environmentObject(model) }
        .task { await model.refreshHotspot() }
        .onAppear { refreshTraffic(model.stats) }
        .onReceive(model.$stats.dropFirst()) { refreshTraffic($0) }
        .onChange(of: isActive) { active in
            if active { refreshTraffic(model.stats) }
        }
    }
    private var coreStoppedCard: some View {
        Panel {
            HStack(spacing: 16) {
                Image(systemName: model.isConfigured ? "power.circle.fill" : "sparkles")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.cyan)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.isConfigured ? "网关核心当前已停止" : "欢迎使用 LAN Proxy Gateway")
                        .font(.system(size: 15, weight: .semibold))
                    Text(model.isConfigured
                         ? "启动后即可自动接管局域网设备流量、提供透明代理与 HTTP/PAC 共享，并启用端到端健康监测。"
                         : "一键初始化配置并启动核心，随后前往「设备接入」即可给 PS5、手机和电视快速配置代理。")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 12)
                Button("设备接入") { model.selectedSection = .devices }
                Button(model.isConfigured ? "启动核心" : "初始化并启动") {
                    model.initializeAndStart()
                }
                .buttonStyle(StudioButtonStyle(primary: true))
                .disabled(model.isBusy)
            }
        }
    }

    private var runtimeStatusStrip: some View {
        let identity = model.stats?.health(for: "proxy")?.egressIdentity ?? model.stats?.health.egressIdentity
        let comps = model.stats?.components ?? []

        return VStack(alignment: .leading, spacing: 0) {
            runtimeEgressAndAccessRow(identity: identity)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

            Divider()
                .overlay(Theme.border.opacity(0.6))
                .padding(.horizontal, 14)

            runtimeComponentsAndPolicyRow(components: comps)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
        }
        .background(Theme.panel.opacity(0.72))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusSmall).stroke(Theme.border, lineWidth: 0.7))
    }

    private func runtimeEgressAndAccessRow(identity: EgressIdentity?) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                Image(systemName: "globe.asia.australia.fill")
                    .font(.system(size: 11.5))
                    .foregroundStyle(identity != nil ? Theme.cyan : Theme.muted)
                Text("出口 IP")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .fixedSize()

                if let identity {
                    Text(identity.ip)
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .layoutPriority(1)
                        .help(identity.ip)

                    if let region = [identity.countryCode, identity.city].compactMap({ $0?.nonEmpty }).joined(separator: " · ").nonEmpty {
                        Text(region)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                            .fixedSize()
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Theme.panelRaised.opacity(0.85))
                            .clipShape(Capsule())
                    }

                    CopyButton(value: identity.ip, label: "公网出口 IP")
                } else {
                    Text("探测中…")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
            }
            .frame(minWidth: 0, alignment: .leading)

            Spacer(minLength: 14)

            HStack(spacing: 8) {
                if let hp = model.status?.httpProxy, hp.enabled, let ip = model.status?.gateway.localIP.nonEmpty {
                    let pacURL = "http://\(ip):\(hp.port)/proxy.pac"
                    Button {
                        model.copyToClipboard(pacURL, label: "PAC 网址")
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "link")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.lime)
                            Text("PAC :\(String(hp.port))")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .lineLimit(1)
                        }
                        .fixedSize()
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Theme.lime.opacity(0.11))
                        .overlay(Capsule().stroke(Theme.lime.opacity(0.28), lineWidth: 0.6))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("点击复制 PAC 自动代理地址：\(pacURL)")
                }

                Button {
                    Task { await model.setLocalSystemProxy(!model.isLocalSystemProxyEnabled) }
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(model.isLocalSystemProxyEnabled ? Theme.cyan : (model.localSystemProxyConflict != nil ? Theme.yellow : Theme.muted.opacity(0.6)))
                            .frame(width: 6, height: 6)
                        Text(model.isTogglingLocalSystemProxy ? "切换中…" : "本机代理 :\(model.localSystemProxyPortText)")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundStyle(model.isLocalSystemProxyEnabled ? Theme.cyan : Theme.text)
                            .lineLimit(1)
                    }
                    .fixedSize()
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(model.isLocalSystemProxyEnabled ? Theme.cyan.opacity(0.14) : Theme.panelRaised.opacity(0.7))
                    .overlay(
                        Capsule().stroke(
                            model.isLocalSystemProxyEnabled ? Theme.cyan.opacity(0.45) : Theme.border.opacity(0.6),
                            lineWidth: 0.7
                        )
                    )
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(model.isTogglingLocalSystemProxy || model.isBusy)
                .help(model.isLocalSystemProxyEnabled
                      ? "本机系统代理已开启 (127.0.0.1:\(model.localSystemProxyPortText))，点击一键关闭"
                      : (model.localSystemProxyConflict.map { "当前系统代理正指向 \($0)（如 Clash Verge）；点击切换为本网关 127.0.0.1:\(model.localSystemProxyPortText)" }
                         ?? "一键将本机系统代理指向本网关 127.0.0.1:\(model.localSystemProxyPortText)"))
            }
            .fixedSize()
        }
    }

    private func runtimeComponentsAndPolicyRow(components: [ComponentHealth]) -> some View {
        let healthyCount = components.filter { $0.running && $0.crashes == 0 }.count
        let allHealthy = !components.isEmpty && healthyCount == components.count
        let hasStopped = components.contains { !$0.running }
        let summaryTint: Color = components.isEmpty ? Theme.muted : (allHealthy ? Theme.lime : (hasStopped ? Theme.coral : Theme.yellow))

        return HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.muted)
                Text("核心组件")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .fixedSize()
                if !components.isEmpty {
                    Text("\(healthyCount)/\(components.count)")
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(summaryTint)
                        .fixedSize()
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(summaryTint.opacity(0.13))
                        .clipShape(Capsule())
                }
            }
            .fixedSize()

            if components.isEmpty {
                Text("等待组件状态…")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
            } else {
                StatusChipFlowLayout(spacing: 6, rowSpacing: 6) {
                    ForEach(components) { comp in
                        let chipTint: Color = comp.running && comp.crashes == 0 ? Theme.lime : (comp.running ? Theme.yellow : Theme.coral)
                        HStack(spacing: 5) {
                            Circle()
                                .fill(chipTint)
                                .frame(width: 6, height: 6)
                            Text(comp.name)
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundStyle(comp.running ? Theme.text.opacity(0.92) : Theme.coral)
                                .lineLimit(1)
                        }
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            comp.running && comp.crashes == 0
                                ? Theme.panelRaised.opacity(0.75)
                                : chipTint.opacity(0.12)
                        )
                        .overlay(
                            Capsule().stroke(
                                comp.running && comp.crashes == 0 ? Theme.border.opacity(0.55) : chipTint.opacity(0.4),
                                lineWidth: 0.6
                            )
                        )
                        .clipShape(Capsule())
                        .help(comp.crashes > 0 ? "\(comp.name) 曾异常重启 \(comp.crashes) 次" : (comp.running ? "\(comp.name) 运行正常" : "\(comp.name) 当前未运行"))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            if components.isEmpty {
                Spacer(minLength: 12)
            }

            Menu {
                Button("故障时自动切直连（推荐）") { Task { await model.setProxyFailAction("direct") } }
                Button("故障时拒绝连接（防直连泄漏）") { Task { await model.setProxyFailAction("reject") } }
                Button("保持代理（不自动回退）") { Task { await model.setProxyFailAction("keep-proxy") } }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "shield.lefthalf.filled")
                        .font(.system(size: 11))
                        .foregroundStyle(model.isProxyDown ? Theme.coral : Theme.cyan)
                    Text("兜底：\(failActionShortLabel)")
                        .font(.system(size: 11, weight: .medium))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                }
                .fixedSize()
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(Theme.panelRaised.opacity(0.75))
                .overlay(Capsule().stroke(Theme.border.opacity(0.6), lineWidth: 0.6))
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(model.isBusy)
            .fixedSize()
            .help("当上游代理端口断开或端到端探测连续失败时的处理策略")
        }
    }

    private var failActionShortLabel: String {
        switch model.proxyFailAction {
        case "reject": return "拒绝防泄漏"
        case "keep-proxy": return "保持代理"
        default: return "自动切直连"
        }
    }

    private func bentoSummary(width: CGFloat) -> some View {
        let cols = width >= 920 ? 4 : (width >= 560 ? 2 : 1)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: cols), spacing: 14) {
            deviceBentoCard
            throughputBentoCard
            trafficBentoCard
            healthBentoCard
        }
    }

    private func bentoHeader(title: String, badge: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(tint.opacity(0.15))
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 24, height: 24)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.muted)
            Spacer(minLength: 4)
            Text(badge)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(Theme.muted.opacity(0.85))
        }
    }

    private var deviceBentoCard: some View {
        Button { model.selectedSection = .devices } label: {
            Panel(padding: 16, accent: Theme.cyan) {
                VStack(alignment: .leading, spacing: 10) {
                    bentoHeader(title: "在线设备", badge: "近 10 分钟", icon: "desktopcomputer", tint: Theme.cyan)
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(model.stats == nil ? "—" : "\(model.activeDeviceCount)")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .monospacedDigit()
                        Text("台")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.muted)
                        Spacer()
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.muted)
                    }
                    Text("已记录 \(model.visibleDevices.count) 台 · 点击管理策略")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
                .frame(minHeight: 96, alignment: .topLeading)
            }
        }
        .buttonStyle(.plain)
        .help("点击前往设备接入与策略管理")
    }

    private var throughputBentoCard: some View {
        Panel(padding: 16, accent: Theme.cyan) {
            VStack(alignment: .leading, spacing: 8) {
                bentoHeader(title: "实时吞吐", badge: "近 1 分钟", icon: "waveform.path.ecg", tint: Theme.cyan)
                NetworkThroughputSummary()
            }
            .frame(minHeight: 96, alignment: .topLeading)
        }
    }

    private var trafficBentoCard: some View {
        let traffic = trafficSummary
        let proxyPct = traffic.total > 0 ? Int((Double(traffic.proxy) / Double(traffic.total) * 100).rounded()) : 0
        return Panel(padding: 16, accent: Theme.lime) {
            VStack(alignment: .leading, spacing: 10) {
                bentoHeader(title: "流量构成", badge: "本季已记录", icon: "chart.bar.fill", tint: Theme.lime)
                HStack(spacing: 14) {
                    trafficMetric("代理", bytes: traffic.proxy, available: traffic.hasData, color: Theme.cyan)
                    trafficMetric("直连", bytes: traffic.direct, available: traffic.hasData, color: Theme.lime)
                }
                VStack(alignment: .leading, spacing: 5) {
                    GeometryReader { geometry in
                        HStack(spacing: 1) {
                            Rectangle()
                                .fill(Theme.cyan)
                                .frame(width: traffic.total > 0 ? geometry.size.width * Double(traffic.proxy) / Double(traffic.total) : 0)
                            Rectangle()
                                .fill(Theme.lime)
                                .frame(width: traffic.total > 0 ? geometry.size.width * Double(traffic.direct) / Double(traffic.total) : 0)
                        }
                    }
                    .frame(height: 6)
                    .background(Theme.panelRaised)
                    .clipShape(Capsule())
                    HStack {
                        Text(traffic.hasData ? "合计 \(shortBytes(traffic.total))" : "等待流量记录")
                        Spacer()
                        if traffic.total > 0 {
                            Text("代理 \(proxyPct)%")
                                .foregroundStyle(Theme.cyan)
                        }
                    }
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.muted)
                }
            }
            .frame(minHeight: 96, alignment: .topLeading)
        }
        .help("按本季度已保留的网关流量记录统计，不包含未经过网关的流量。" + (traffic.unclassified > 0 ? "另有 \(shortBytes(traffic.unclassified)) 历史流量未标注出口，不计入代理或直连。" : ""))
    }

    private var healthBentoCard: some View {
        let tint: Color = !model.isRunning ? Theme.muted : (model.isProxyDown ? Theme.coral : Theme.lime)
        return Panel(padding: 16, accent: tint) {
            VStack(alignment: .leading, spacing: 8) {
                bentoHeader(
                    title: "出口健康",
                    badge: "近 5 分钟",
                    icon: model.isProxyDown ? "exclamationmark.shield.fill" : "checkmark.shield.fill",
                    tint: tint
                )
                NetworkGlobalHealthSummary()
            }
            .frame(minHeight: 96, alignment: .topLeading)
        }
    }

    private func trafficMetric(_ title: String, bytes: Int64, available: Bool, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10)).foregroundStyle(Theme.muted)
            Text(available ? shortBytes(bytes) : "—")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
    }
}

private struct NetworkSummaryLayout: Layout {
    static let spacing: CGFloat = 24
    static let breakpoint: CGFloat = 880

    static func wideWidths(for width: CGFloat) -> [CGFloat] {
        let available = max(0, width - spacing * 3)
        return [available * 0.18, available * 0.36, available * 0.28, available * 0.18]
    }
    private func rows(width: CGFloat) -> [(indices: [Int], widths: [CGFloat])] {
        if width >= Self.breakpoint { return [([0, 1, 2, 3], Self.wideWidths(for: width))] }
        if width < 540 { return (0..<4).map { ([$0], [width]) } }
        let available = width - Self.spacing
        return [([0, 1], [available / 3, available * 2 / 3]),
                ([2, 3], [available * 0.6, available * 0.4])]
    }
    private func height(for row: (indices: [Int], widths: [CGFloat]), subviews: Subviews) -> CGFloat {
        zip(row.indices, row.widths).map { index, width in
            subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil)).height
        }.max() ?? 0
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? Self.breakpoint
        let rows = rows(width: width)
        return CGSize(width: width, height: rows.reduce(CGFloat(0)) { $0 + height(for: $1, subviews: subviews) } + CGFloat(rows.count - 1) * 16)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var vertical = bounds.minY
        for row in rows(width: bounds.width) {
            let rowHeight = height(for: row, subviews: subviews)
            var horizontal = bounds.minX
            for (index, width) in zip(row.indices, row.widths) {
                subviews[index].place(at: CGPoint(x: horizontal, y: vertical), anchor: .topLeading,
                                      proposal: ProposedViewSize(width: width, height: rowHeight))
                horizontal += width + Self.spacing
            }
            vertical += rowHeight + 16
        }
    }
}

private struct NetworkSummarySeparators: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard rect.width >= NetworkSummaryLayout.breakpoint else { return path }
        var horizontal = rect.minX
        for width in NetworkSummaryLayout.wideWidths(for: rect.width).dropLast() {
            horizontal += width + NetworkSummaryLayout.spacing
            let position = horizontal - NetworkSummaryLayout.spacing / 2
            path.move(to: CGPoint(x: position, y: rect.minY + 1))
            path.addLine(to: CGPoint(x: position, y: rect.maxY - 1))
        }
        return path
    }
}

private struct NetworkGlobalHealthSummary: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.networkPageActive) private var isActive
    @State private var current = NetworkGlobalHealth(stats: nil, proxyConfigured: false, isRunning: false)
    @State private var history: [NetworkGlobalHealth] = []
    private var proxyConfigured: Bool { (model.status?.proxy ?? model.stats?.proxy)?.isEmpty == false }
    private func refresh(_ stats: RuntimeStats?) {
        guard isActive else { return }
        let now = Date()
        current = NetworkGlobalHealth(stats: stats, proxyConfigured: proxyConfigured,
                                      isRunning: model.isRunning, at: now)
        history = (0..<30).map { slot in
            NetworkGlobalHealth(stats: stats, proxyConfigured: proxyConfigured, isRunning: model.isRunning,
                                at: now.addingTimeInterval(Double(slot - 29) * 10))
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(current.title)
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundStyle(current.hasFailure ? Theme.coral : Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Spacer(minLength: 4)
                Text("\(current.healthyCount)/\(current.conditions.count)")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(current.hasFailure ? Theme.coral : Theme.lime)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background((current.hasFailure ? Theme.coral : Theme.lime).opacity(0.14))
                    .clipShape(Capsule())
            }
            HStack(spacing: 2.5) {
                ForEach(Array(history.enumerated()), id: \.offset) { _, sample in
                    RoundedRectangle(cornerRadius: 2.5).fill(color(sample)).frame(height: 16)
                        .help("近期探测与连接响应 · \(sample.title) · 正常 \(sample.healthyCount)/\(sample.conditions.count)")
                }
            }
        }.help("汇总已配置的代理与直连出口，拒绝规则不计入。正常数来自各出口的独立探测或真实连接响应；直连探测百度，无记录显示待检测。时间条回看近 5 分钟的探测与连接响应，不把单个出口延迟当作全局延迟。")
            .onAppear { refresh(model.stats) }
            .onReceive(model.$stats.dropFirst()) { refresh($0) }
            .onChange(of: model.isRunning) { _ in refresh(model.stats) }
            .onChange(of: proxyConfigured) { _ in refresh(model.stats) }
            .onChange(of: isActive) { active in
                if active { refresh(model.stats) }
            }
    }
    private func color(_ health: NetworkGlobalHealth) -> Color {
        if health.hasFailure { return health.healthyCount > 0 ? Theme.yellow : Theme.coral }
        if health.healthyCount == health.conditions.count { return Theme.lime }
        return Theme.border.opacity(0.5)
    }
}

struct NetworkStabilityCard: View {
    @EnvironmentObject private var model: AppModel
    @State private var probe: ProbePoint?
    var compact = false
    var summary = false
    private var points: [ProbePoint] { (model.stats?.health.history ?? []).filter { (0...300).contains(Date().timeIntervalSince($0.at)) } }
    private var latest: ProbePoint? { points.last.flatMap { Date().timeIntervalSince($0.at) < 30 ? $0 : nil } }
    var body: some View {
        Group {
            if summary { summaryContent }
            else if compact { content }
            else { Panel { content.frame(height: 270) } }
        }.sheet(item: $probe) { p in SheetFrame(title: "探测记录", sizing: .probe) { Text(p.at.formatted()); Text(p.ok ? formatMS(p.latencyMS) : "未收到探测响应") } }
    }
    private var summaryContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("网络稳定性").font(.caption)
                Spacer(minLength: 4)
                Text("近 5 分钟").font(.system(size: 9))
            }.foregroundStyle(Theme.muted)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(points.isEmpty ? "—" : String(format: "%.1f%%", Double(points.filter(\.ok).count) / Double(points.count) * 100))
                    .font(.system(size: 22, weight: .semibold)).monospacedDigit()
                Text(latest.map { $0.ok ? formatMS($0.latencyMS) : "探测失败" } ?? "等待探测")
                    .font(.system(size: 10)).foregroundStyle(latest.map { !$0.ok ? Theme.coral : $0.latencyMS > 500 ? Theme.yellow : Theme.lime } ?? Theme.muted)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }.frame(height: 28, alignment: .leading)
            historyBar(height: 12).frame(height: 20, alignment: .center)
        }.help("近 5 分钟当前出口探测可用率；不代表设备 Wi-Fi 或所有网站。点击时间条查看探测记录。")
    }
    private func historyBar(height: CGFloat) -> some View {
        HStack(spacing: 3) {
            ForEach(0..<30, id: \.self) { slot in
                let time = Date().addingTimeInterval(Double(slot - 29) * 10)
                let point = points.last { abs($0.at.timeIntervalSince(time)) <= 5 }
                Button { probe = point } label: {
                    RoundedRectangle(cornerRadius: 2).fill(point.map { !$0.ok ? Theme.coral : $0.latencyMS > 500 ? Theme.yellow : Theme.lime } ?? Theme.border.opacity(0.4)).frame(height: height)
                }.buttonStyle(.plain).disabled(point == nil)
                    .help(point.map { $0.ok ? formatMS($0.latencyMS) : "探测失败" } ?? "无数据")
                    .accessibilityLabel(point.map { "\($0.at.formatted())，\($0.ok ? formatMS($0.latencyMS) : "探测失败")" } ?? "无探测数据")
            }
        }
    }
    private var content: some View {
        VStack(alignment: .leading, spacing: compact ? 12 : 18) {
            HStack {
                Text(compact ? "最近 5 分钟稳定性" : "网络稳定性").font(.system(size: 15, weight: .semibold))
                Spacer()
                if !compact { StudioTag(text: latest?.ok == true ? "最近探测成功" : latest == nil ? "等待探测" : "探测失败", tint: latest?.ok == true ? Theme.cyan : Theme.muted) }
            }
            HStack(alignment: .firstTextBaseline) {
                Text(points.isEmpty ? "—" : String(format: "%.1f%%", Double(points.filter(\.ok).count) / Double(points.count) * 100))
                    .font(.system(size: compact ? 24 : 36, weight: .semibold)).monospacedDigit()
                Text("探测可用率").font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                if !compact {
                    VStack(alignment: .trailing, spacing: 8) {
                        Text(model.stats?.egress == "proxy" ? "代理出口" : "本机直连").foregroundStyle(Theme.cyan)
                        Text(latest.map { $0.ok ? "最近响应 · " + formatMS($0.latencyMS) : "探测失败" } ?? "等待新探测").foregroundStyle(Theme.muted)
                    }.font(.system(size: 11))
                }
            }
            if !compact { Spacer(minLength: 0) }
            HStack { Text("近 5 分钟稳定情况"); Spacer(); Text("每 10 秒") }.font(.system(size: 11)).foregroundStyle(Theme.muted)
            historyBar(height: compact ? 32 : 35)
            HStack { Text("5 分钟前"); Spacer(); Text("现在") }.font(.system(size: 11)).foregroundStyle(Theme.muted)
            Text("当前出口独立探测，不代表设备 Wi-Fi 或所有网站。")
                .font(.caption2).foregroundStyle(Theme.muted)
        }
    }
}

struct NetworkThroughputSummary: View {
    @EnvironmentObject private var model: AppModel
    private var end: Date { Date() }
    private var points: [TrafficPoint] { (model.stats?.relay.traffic ?? []).filter { (0...60).contains(end.timeIntervalSince($0.at)) } }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                rate(points.last?.down, icon: "arrow.down", color: Theme.cyan)
                rate(points.last?.up, icon: "arrow.up", color: Theme.yellow)
            }
            Chart(points) { point in
                AreaMark(
                    x: .value("时间", point.at),
                    y: .value("下载", Double(point.down) / 5)
                )
                .interpolationMethod(.catmullRom)
                .foregroundStyle(
                    LinearGradient(
                        colors: [Theme.cyan.opacity(0.32), Theme.cyan.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                LineMark(x: .value("时间", point.at), y: .value("下载", Double(point.down) / 5), series: .value("方向", "下载"))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(Theme.cyan)
                    .lineStyle(StrokeStyle(lineWidth: 1.8))
                LineMark(x: .value("时间", point.at), y: .value("上传", Double(point.up) / 5), series: .value("方向", "上传"))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(Theme.yellow.opacity(0.85))
                    .lineStyle(StrokeStyle(lineWidth: 1.3))
            }
            .chartXScale(domain: end.addingTimeInterval(-60)...end)
            .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
            .frame(height: 30)
            .overlay { if points.isEmpty { Text("等待流量采样").font(.system(size: 10)).foregroundStyle(Theme.muted) } }
        }.help("最近 1 分钟吞吐趋势，青色下载、黄色上传；核心每 5 秒采样。")
    }
    private func rate(_ bytes: Int64?, icon: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 10.5, weight: .bold))
            Text(bytes.map { shortBytes($0 / 5) } ?? "—")
                .font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text("/s").font(.system(size: 9.5))
        }.foregroundStyle(color)
    }
}

private struct StatusChipFlowLayout: Layout {
    var spacing: CGFloat = 6
    var rowSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxRowWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                maxRowWidth = max(maxRowWidth, x - spacing)
                x = 0
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        if x > 0 {
            maxRowWidth = max(maxRowWidth, x - spacing)
        }
        let finalWidth = maxWidth.isFinite ? max(maxRowWidth, min(maxWidth, maxRowWidth)) : maxRowWidth
        return CGSize(width: finalWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + rowSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

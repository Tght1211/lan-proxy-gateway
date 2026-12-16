import SwiftUI

private struct NetworkNode: Identifiable {
    let id: String, title: String, icon: String, detail: String
    let column: Int
    let row: Double
    let destination: NetworkSheet?
    var inactive = false
    var note: String? = nil
    var captionHeight: CGFloat { column == 0 ? 34 : 54 }
}
private struct NetworkFlight: Identifiable {
    let id = UUID()
    let connection: ConnectionInfo
    let path: [String]
    let start: Date
    var duration: Double {
        guard let ms = connection.responseMS else { return 1.8 }
        return min(3.0, max(0.8, 0.8 + Double(ms) / 2500))
    }
    var lifetime: Double { duration + 3 }
    var presentation: NetworkRequestPresentation { NetworkRequestPresentation(connection: connection) }
}

private struct TopologyLabel: View {
    let node: NetworkNode
    let highlighted: Bool
    let hovered: Bool
    let probe: ProbePoint?
    let alarm: Bool
    @Environment(\.consolePalette) private var theme

    var body: some View {
        VStack(spacing: 0) {
            TopologySymbol(id: node.id, icon: node.icon, highlighted: highlighted,
                           hovered: hovered, alarm: alarm)
            VStack(spacing: 3) {
                Text(node.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(hovered ? theme.cyan : theme.text)
                    .minimumScaleFactor(0.82)
                Text(node.detail)
                    .font(.system(size: 10.5)).monospacedDigit()
                    .foregroundStyle(alarm ? theme.coral : theme.muted)
                    .truncationMode(.middle)
                if let probe {
                    Label(probe.ok ? formatMS(probe.latencyMS) : "未响应",
                          systemImage: probe.ok ? "waveform.path.ecg" : "exclamationmark.triangle.fill")
                        .font(.system(size: 10, weight: .medium)).monospacedDigit()
                        .foregroundStyle(probe.ok ? theme.lime : theme.coral)
                }
            }
            .lineLimit(1)
            .frame(height: node.captionHeight, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct NetworkTopologyView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.networkPageActive) private var isActive
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @AppStorage("networkFlowPalette") private var palette: NetworkFlowPalette = .status
    @State private var feed = NetworkEventFeed()
    @State private var flights: [NetworkFlight] = []
    @State private var inactiveDevicesExpanded = false
    @State private var hoveredNode: String?
    @State private var deviceFilter = ""
    @Binding var focused: Bool
    let viewportHeight: CGFloat
    let onSelect: (NetworkSheet) -> Void
    private var network: HotspotStatus? { model.stats?.hotspot ?? model.hotspot }
    private func topologyDevices(_ all: [UsageAggregate]) -> NetworkTopologyDevices {
        let visible = all.first(where: { $0.name == deviceFilter }).map { [$0] } ?? all
        let inactive = Set(visible.filter { model.isDeviceInactive($0) }.map(\.name))
        return NetworkTopologyDevices(visible, inactive: inactive, expanded: inactiveDevicesExpanded)
    }
    private func nodes(for projection: NetworkTopologyDevices) -> [NetworkNode] {
        let devices = projection.devices
        let count = projection.nodeCount
        var list: [NetworkNode] = devices.enumerated().map { index, d in
            NetworkNode(id: "device:" + d.name, title: model.effectiveDeviceLabel(for: d.name).nonEmpty ?? d.name,
                        icon: deviceIcon(label: model.effectiveDeviceLabel(for: d.name)), detail: shortBytes(d.total), column: 0, row: count > 1 ? Double(index) * 3 / Double(count - 1) : 1.5, destination: .device(d.name), inactive: model.isDeviceInactive(d), note: d.name)
        }
        if count == 0 {
            list.append(NetworkNode(id: "empty", title: "接入设备", icon: "plus", detail: "查看指南",
                                    column: 0, row: 1.5, destination: .access(model.status?.accessMode == "hotspot" ? "wifi" : "gateway")))
        }
        if projection.hasInactiveGroup {
            list.append(NetworkNode(id: "inactive-devices", title: "闲置设备 · \(projection.inactiveDevices.count) 台",
                                    icon: "network", detail: inactiveDevicesExpanded ? "点击收起 ▴" : "点击展开 ▾",
                                    column: 0, row: count > 1 ? 3 : 1.5, destination: nil, inactive: true))
        }
        let hotspotAddress = network?.ip.nonEmpty ?? "尚未发现"
        let localAddress = model.status?.gateway.localIP
        list.append(NetworkNode(id: "wifi", title: "Wi-Fi 热点", icon: "wifi", detail: network?.applied == true ? "已接管" : "未接管", column: 1, row: 0, destination: .access("wifi")))
        list.append(NetworkNode(id: "gateway", title: "静态网关", icon: "cable.connector", detail: "手动网关", column: 1, row: 1.5, destination: .access("gateway")))
        list.append(NetworkNode(id: "http", title: "HTTP / PAC", icon: "network", detail: model.status?.httpProxy?.enabled == true ? "已启用" : "未启用", column: 1, row: 3, destination: .access("http")))
        list.append(NetworkNode(id: "hotspot", title: "热点网关", icon: "wifi.router", detail: hotspotAddress, column: 2, row: 0.5, destination: .gateway(hotspotAddress)))
        list.append(NetworkNode(id: "lan", title: "局域网入口", icon: "server.rack", detail: localAddress?.nonEmpty ?? "尚未发现", column: 2, row: 2.5, destination: .gateway(localAddress ?? "—")))
        list.append(NetworkNode(id: "policy", title: "设备策略", icon: "slider.horizontal.3", detail: "设备优先", column: 3, row: 1.5, destination: .policy))
        list.append(NetworkNode(id: "rules", title: "分流规则", icon: "arrow.triangle.branch", detail: "\(model.status?.routing?.count ?? 0) 条规则", column: 4, row: 1.5, destination: .rules))
        list.append(NetworkNode(id: "learning", title: "自动学习", icon: "sparkles", detail: (model.stats?.fallback?.settings?.enabled).map { $0 ? "已开启" : "已关闭" } ?? "补充域名策略", column: 4, row: 3, destination: .learning))
        list.append(NetworkNode(id: "direct", title: "本机直连", icon: "arrow.up.right", detail: "DIRECT", column: 5, row: 1.5, destination: .direct))
        list.append(NetworkNode(id: "reject", title: "拒绝", icon: "nosign", detail: "本机终止", column: 5, row: 3, destination: .reject))
        list.append(NetworkNode(id: "internet", title: "互联网", icon: "globe", detail: "目标服务", column: 6, row: 1.5, destination: .internet))
        if let proxy = model.status?.proxy?.nonEmpty {
            let protocolName = proxy.split(separator: " ").first.map { $0.uppercased() } ?? "代理"
            let label = proxy.split(separator: ":").last.flatMap { Int($0) }.map { "\(protocolName) · \($0)" }
            let proxyDetail = model.isProxyDown ? model.snapshot.policy.label : (label ?? proxy)
            list.append(NetworkNode(id: "proxy", title: "代理出口", icon: "cloud", detail: proxyDetail,
                                    column: 5, row: 0, destination: .proxy, note: proxy))
        }
        return list
    }
    var body: some View {
        let all = model.visibleDevices
        let devices = topologyDevices(all)
        let items = nodes(for: devices)
        let selected = items.first { $0.id == hoveredNode }
        let collapsed = inactiveDevicesExpanded || !devices.hasInactiveGroup
            ? Set<String>() : Set(devices.inactiveDevices.map(\.name))
        let active = model.stats?.relay.active ?? []
        let activeCount = deviceFilter.isEmpty ? active.count : active.filter { $0.srcIP == deviceFilter }.count
        let routes = TopologyRoutes(connections: active + (model.stats?.relay.recent ?? []),
                                    hotspot: network, visible: Set(items.map(\.id)),
                                    collapsed: collapsed, focus: selected?.id)
        return Panel(padding: 16) {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.cyan)
                    Text("网络拓扑").font(.system(size: 15, weight: .semibold))
                    Divider().frame(height: 14)
                    if all.count > 1 {
                        devicePicker(all)
                    } else {
                        Text("\(all.count) 台设备").font(.callout).foregroundStyle(Theme.muted)
                    }
                    Text("\(activeCount) 条活动连接")
                        .font(.callout).monospacedDigit().foregroundStyle(Theme.muted)
                    Spacer()
                    NetworkFlowPalettePicker()
                    Button { model.selectedSection = .connections } label: {
                        Label("流量记录", systemImage: "list.bullet")
                    }
                    Button { focused.toggle() } label: {
                        Image(systemName: focused ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }.buttonStyle(ChromeIconStyle())
                        .help(focused ? "恢复总览" : "放大拓扑图")
                        .accessibilityLabel(focused ? "恢复总览" : "放大拓扑图")
                }
                GeometryReader { geo in
                    let positions = Dictionary(uniqueKeysWithValues: items.map {
                        ($0.id, position($0, width: geo.size.width, height: geo.size.height))
                    })
                    let width = geo.size.width / 7
                    ZStack(alignment: .topLeading) {
                        TopologyBackdrop(positions: positions, routes: routes, focus: selected?.id,
                                         proxyDown: model.isProxyDown)
                        stageHeaders(width: width)
                        ForEach(items) { node in
                            if let center = positions[node.id] {
                                nodeButton(node, width: width, routes: routes, selected: selected)
                                    .position(x: center.x, y: center.y + node.captionHeight / 2)
                            }
                        }
                        if !flights.isEmpty {
                            animatedLayer(positions: positions, labelWidth: width - 6, focus: selected?.id)
                                .allowsHitTesting(false)
                        }
                    }
                }
                .frame(height: max(NetworkTopologyLayout.minimumHeight(deviceCount: devices.nodeCount),
                                   focused ? viewportHeight - 158 : 0))
                .background(Theme.canvas.opacity(Theme.palette.isDark ? 0.78 : 0.65))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.border.opacity(0.7)))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                footer(selected, routes: routes)
            }
        }
        .onChange(of: model.stats?.uptimeSec) { _ in sample() }
        .onAppear { sample() }
        .onChange(of: all.map(\.name)) { addresses in
            if !deviceFilter.isEmpty && !addresses.contains(deviceFilter) { deviceFilter = "" }
        }
        .onChange(of: items.map(\.id)) { ids in
            if let hoveredNode, !ids.contains(hoveredNode) { self.hoveredNode = nil }
        }
        .onChange(of: devices.hasInactiveGroup) { hasGroup in
            if !hasGroup { inactiveDevicesExpanded = false }
        }
        .onChange(of: isActive) { active in
            if active { sample() } else { reset() }
        }
        .onDisappear { reset() }
    }

    private func devicePicker(_ devices: [UsageAggregate]) -> some View {
        let name = model.effectiveDeviceLabel(for: deviceFilter).nonEmpty ?? deviceFilter
        let shortName = name.count > 14 ? String(name.prefix(12)) + "…" : name
        return Menu {
            Picker("追踪设备", selection: $deviceFilter) {
                Text("全部设备").tag("")
                ForEach(devices.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { device in
                    let label = model.effectiveDeviceLabel(for: device.name)
                    Text(label.isEmpty ? device.name : "\(label) · \(device.name)").tag(device.name)
                }
            }.pickerStyle(.inline).labelsHidden()
        } label: {
            Text(deviceFilter.isEmpty ? "全部设备 (\(devices.count))" : shortName)
                .font(.callout).lineLimit(1).truncationMode(.middle)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("追踪设备")
        .help("只查看指定设备的路径，保持分流策略不变")
    }

    private func stageHeaders(width: CGFloat) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(["终端", "网络接入", "分流决策", "出口与目标"].enumerated()), id: \.offset) { index, name in
                HStack(spacing: 7) {
                    Rectangle().fill(Theme.border).frame(height: 1)
                    Text("0\(index + 1)").font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.cyan)
                    Text(name).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted).fixedSize()
                    Rectangle().fill(Theme.border).frame(height: 1)
                }.padding(.horizontal, 12).frame(width: width * (index == 0 ? 1 : 2), height: 36)
            }
        }.accessibilityHidden(true)
    }

    private func nodeButton(_ node: NetworkNode, width: CGFloat, routes: TopologyRoutes, selected: NetworkNode?) -> some View {
        let hover = selected?.id == node.id
        let highlighted = routes.focused.nodes.contains(node.id)
        let alarm = node.id == "proxy" && model.isProxyDown
        let dim = selected != nil && !hover && !highlighted
        return Button {
            if node.id == "inactive-devices" { inactiveDevicesExpanded.toggle() }
            else if let destination = node.destination { onSelect(destination) }
        } label: {
            TopologyLabel(node: node, highlighted: highlighted, hovered: hover,
                          probe: recentProbe(for: node.id), alarm: alarm)
                .frame(width: min(108, width - 8))
                .opacity(dim && !alarm ? 0.48 : node.inactive && !hover ? 0.7 : 1)
        }
        .buttonStyle(.plain)
        .animation(reducedMotion ? nil : .easeOut(duration: 0.14), value: dim)
        .help(node.title + " · " + (node.note ?? node.detail))
        .onHover { inside in
            if inside { hoveredNode = node.id }
            else if hoveredNode == node.id { hoveredNode = nil }
        }
    }

    private func footer(_ node: NetworkNode?, routes: TopologyRoutes) -> some View {
        HStack(spacing: 8) {
            if let node {
                Image(systemName: "scope").foregroundStyle(Theme.cyan)
                Text(node.title).fontWeight(.semibold)
                Text(node.id == "learning" || node.id == "empty" ? node.detail :
                     routes.focused.count == 0 ? "当前样本无路径" : "关联 \(routes.focused.count) 条连接")
                    .foregroundStyle(Theme.muted)
            } else {
                Image(systemName: "cursorarrow.rays").foregroundStyle(Theme.muted)
                Text("悬停追踪路径，点按查看详情").foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 4)
            HStack(spacing: 12) {
                Path { p in p.move(to: .init(x: 0, y: 4)); p.addLine(to: .init(x: 18, y: 4)) }
                    .stroke(Theme.cyan, lineWidth: 2).frame(width: 18, height: 8)
                Text("活动及最近连接").padding(.leading, -7)
                Path { p in p.move(to: .init(x: 0, y: 4)); p.addLine(to: .init(x: 18, y: 4)) }
                    .stroke(Theme.muted, style: StrokeStyle(lineWidth: 1, dash: [3, 3])).frame(width: 18, height: 8)
                Text("配置路径").padding(.leading, -7)
                Divider().frame(height: 12)
                legend(palette == .status ? "正常" : "同域名同色", color: palette.hues[0].color)
                legend("> 500 ms", color: Theme.yellow)
                legend("错误", color: Theme.coral)
            }.foregroundStyle(Theme.muted).help(palette.detail).fixedSize()
        }.font(.system(size: 11)).lineLimit(1).frame(height: 18)
    }

    private func animatedLayer(positions: [String: CGPoint], labelWidth: CGFloat, focus: String?) -> some View {
        let visible = flights.filter { flight in
            (focus.map(flight.path.contains) ?? true) && flight.path.allSatisfy { positions[$0] != nil }
        }
        return TimelineView(.animation(minimumInterval: reducedMotion ? 0.5 : 1.0 / 24,
                                       paused: !isActive || visible.isEmpty)) { timeline in
            Canvas { context, _ in
                let live = visible.filter {
                    let elapsed = timeline.date.timeIntervalSince($0.start)
                    return elapsed >= 0 && elapsed < $0.duration
                }
                for flight in live where !reducedMotion {
                    let phase = timeline.date.timeIntervalSince(flight.start) / flight.duration
                    let progress = phase * Double(flight.path.count - 1)
                    let segment = min(flight.path.count - 2, Int(progress))
                    let link = TopologyLink(flight.path[segment], flight.path[segment + 1])
                    guard let wire = TopologyWire(link, positions: positions) else { continue }
                    drawPulse(wire: wire, progress: progress - Double(segment),
                              color: palette.hue(for: flight.presentation).color, context: &context)
                }
                for id in ["internet", "reject"] {
                    if let arrival = destinationFlight(for: id, at: timeline.date, in: visible), let position = positions[id] {
                        let elapsed = timeline.date.timeIntervalSince(arrival.start)
                        let begins = reducedMotion ? 0 : arrival.duration * 0.85
                        let motion = NetworkFloatingTextMotion.frame(at: (elapsed - begins) / (arrival.lifetime - begins), reducedMotion: reducedMotion)
                        var textContext = context
                        textContext.opacity = motion.opacity
                        let center = id == "reject"
                            ? CGPoint(x: positions["internet"]?.x ?? position.x, y: position.y - motion.lift * 0.5)
                            : CGPoint(x: position.x, y: position.y - 40 - motion.lift)
                        drawFloatingText(id: arrival.id.uuidString + ":host", at: CGPoint(x: center.x, y: center.y - 8), context: &textContext)
                        drawFloatingText(id: arrival.id.uuidString + ":result", at: CGPoint(x: center.x, y: center.y + 8), context: &textContext)
                    }
                }
                for stage in ["policy", "rules"] where !reducedMotion {
                    let flight = live.last {
                        let phase = timeline.date.timeIntervalSince($0.start) / $0.duration
                        return stage == "policy" ? phase > 0.38 && phase < 0.58 : phase >= 0.58 && phase < 0.8
                    }
                    if let flight, let position = positions[stage] {
                        let phase = timeline.date.timeIntervalSince(flight.start) / flight.duration
                        let progress = stage == "policy" ? (phase - 0.38) / 0.2 : (phase - 0.58) / 0.22
                        let motion = NetworkFloatingTextMotion.frame(at: progress)
                        var textContext = context
                        textContext.opacity = 0.9 * motion.opacity
                        drawFloatingText(id: flight.id.uuidString + ":" + stage,
                                         at: CGPoint(x: position.x, y: position.y - 34 - motion.lift), context: &textContext)
                    }
                }
            } symbols: {
                ForEach(visible) { flight in
                    floatingTextSymbol(flight.connection.dstHost, color: Theme.muted, width: labelWidth)
                        .tag(flight.id.uuidString + ":host")
                    floatingTextSymbol(flight.presentation.label, color: palette.hue(for: flight.presentation).color, width: labelWidth)
                        .tag(flight.id.uuidString + ":result")
                    floatingTextSymbol(policyLabel(flight.connection), color: palette.hue(for: flight.presentation).color, width: labelWidth)
                        .tag(flight.id.uuidString + ":policy")
                    floatingTextSymbol(ruleLabel(flight.connection), color: palette.hue(for: flight.presentation).color, width: labelWidth)
                        .tag(flight.id.uuidString + ":rules")
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("最近采样连接")
        .accessibilityValue(visible.last.map { $0.connection.dstHost + "，" + $0.presentation.label } ?? "暂无新连接")
    }
    private func floatingTextSymbol(_ value: String, color: Color, width: CGFloat) -> some View {
        Text(value).font(.system(size: 10, weight: .medium)).foregroundStyle(color)
            .monospacedDigit().lineLimit(1).frame(width: width, height: 16)
    }
    private func drawFloatingText(id: String, at center: CGPoint, context: inout GraphicsContext) {
        guard let symbol = context.resolveSymbol(id: id) else { return }
        context.draw(symbol, at: center)
    }
    private func recentProbe(for exit: String) -> ProbePoint? {
        guard exit == "proxy" || exit == "direct" else { return nil }
        if exit == "proxy" && model.isProxyDown { return nil }
        return model.stats?.recentProbe(for: exit)
    }
    private func position(_ n: NetworkNode, width: Double, height: Double) -> CGPoint {
        CGPoint(x: width * (Double(n.column) + 0.5) / 7,
                y: NetworkTopologyLayout.verticalPosition(row: n.row, height: height))
    }
    private func legend(_ title: String, color: Color) -> some View {
        HStack(spacing: 4) { Circle().fill(color).frame(width: 6, height: 6); Text(title) }
            .font(.system(size: 10.5)).foregroundStyle(Theme.muted)
    }
    private func destinationFlight(for node: String, at date: Date, in visible: [NetworkFlight]) -> NetworkFlight? {
        guard node == "internet" || node == "reject" else { return nil }
        return visible.last {
            let elapsed = date.timeIntervalSince($0.start)
            return $0.path.last == node && elapsed >= (reducedMotion ? 0 : $0.duration * 0.85) && elapsed < $0.lifetime
        }
    }
    private func policyLabel(_ c: ConnectionInfo) -> String {
        switch model.deviceOverride(for: c.srcIP) {
        case "proxy": return "设备指定代理"
        case "direct": return "设备指定直连"
        case "reject": return "设备拒绝"
        default: return "遵循流量规则"
        }
    }
    private func ruleLabel(_ c:ConnectionInfo)->String {
        if c.outcome == .rejected { return "规则拒绝" }
        if c.fallback { return c.viaProxy ? "二次尝试代理":"降级直连" }
        if c.viaProxy { return "规则代理" }
        return "直连访问"
    }
    private func drawPulse(wire: TopologyWire, progress: Double, color: Color, context: inout GraphicsContext) {
        for index in (0...8).reversed() {
            let t = progress - Double(index) * 0.026
            guard t >= 0 else { continue }
            let point = wire.point(t)
            let strength = 1 - Double(index) / 9
            let r = 2.8 * strength
            if index == 0 {
                context.fill(Path(ellipseIn: CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12)),
                             with: .color(color.opacity(0.24)))
            }
            context.fill(Path(ellipseIn: CGRect(x: point.x - r, y: point.y - r, width: 2*r, height: 2*r)),
                         with: .color(color.opacity(strength)))
        }
    }

    private func reset() {
        flights = []
        feed.reset()
        hoveredNode = nil
    }

    private func sample() {
        guard isActive else { return }
        guard let stats = model.stats else { reset(); return }
        let fresh = feed.ingest(stats.relay.active + stats.relay.recent, uptime: stats.uptimeSec)
        let now = Date()
        flights.removeAll { now.timeIntervalSince($0.start) > $0.lifetime }
        guard !fresh.isEmpty else { return }
        let known = Set(nodes(for: topologyDevices(model.visibleDevices)).map(\.id))
        for (index, connection) in fresh.suffix(8).enumerated() {
            guard let path = TopologyRoutes.path(for: connection, hotspot: network),
                  path.allSatisfy(known.contains) else { continue }
            flights.append(NetworkFlight(connection: connection, path: path,
                                         start: now.addingTimeInterval(Double(index) * 0.15)))
        }
        flights = Array(flights.suffix(16))
    }
}

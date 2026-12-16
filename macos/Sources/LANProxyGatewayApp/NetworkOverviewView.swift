import SwiftUI
import Charts

struct NetworkOverviewView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.networkPageActive) private var isActive
    @State private var sheet: NetworkSheet?
    @State private var topologyFocused = false
    @State private var trafficSummary = NetworkTrafficSummary(rows: nil)
    private func refreshTraffic(_ stats: RuntimeStats?) {
        guard isActive else { return }
        trafficSummary = NetworkTrafficSummary(rows: stats?.usageHistory)
    }
    var body: some View {
        GeometryReader { viewport in
            ScrollViewReader { reader in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 18) {
                        if let status = model.status {
                            if model.stats != nil {
                                if !topologyFocused {
                                    summary { reader.scrollTo("runtime", anchor: .top) }
                                }
                                NetworkTopologyView(focused: $topologyFocused, viewportHeight: viewport.size.height) { sheet = $0 }
                                RuntimeControls().id("runtime")
                                NetworkExitsView(availableWidth: max(0, viewport.size.width - 44))
                            } else {
                                if !status.running { coreStoppedCard }
                                if status.configured { savedConfiguration(status) }
                            }
                        } else if model.snapshot.issue == nil {
                            ProgressView("正在读取网关状态…").frame(maxWidth: .infinity).padding(.top, 60)
                        } else {
                            VStack(spacing: 10) {
                                GatewayArtwork().frame(width: 210, height: 150)
                                Text("暂时无法确认网关是否运行").font(.headline)
                                Text("应用会自动重试。读取到配置后，就可以继续管理设备和规则。")
                                    .foregroundStyle(Theme.muted)
                            }.frame(maxWidth: .infinity).padding(.top, 82)
                        }
                    }.padding(22).frame(maxWidth: .infinity).id("overviewTop")
                }
                .onChange(of: topologyFocused) { _ in reader.scrollTo("overviewTop", anchor: .top) }
            }
        }
        .sheet(item: $sheet) { NetworkSheetContent(destination: $0).environmentObject(model) }
        .task { await model.refreshHotspot() }
        .onAppear { refreshTraffic(model.stats) }
        .onReceive(model.$snapshot.map(\.stats).dropFirst()) { refreshTraffic($0) }
        .onChange(of: isActive) { active in
            if active { refreshTraffic(model.stats) }
        }
    }
    private var coreStoppedCard: some View {
        Panel {
            HStack(spacing: 16) {
                GatewayArtwork().frame(width: 220, height: 150)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.isConfigured ? "网关核心当前已停止" : "欢迎使用 LAN Proxy Gateway")
                        .font(.system(size: 22, weight: .bold))
                    Text(model.isConfigured
                         ? "启动后将按当前配置转发已接入设备的流量。可在「设备接入」查看连接方式。"
                         : "一键初始化配置并启动核心，随后前往「设备接入」即可给 PS5、手机和电视快速配置代理。")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 12)
                Button(model.isConfigured ? "启动核心" : "初始化并启动") {
                    model.initializeAndStart()
                }
                .buttonStyle(StudioButtonStyle(primary: true))
                .disabled(model.isBusy)
            }
        }
    }

    private func savedConfiguration(_ status: GatewayStatus) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("已保存的配置").font(.headline)
                Spacer()
                if status.running {
                    Text("实时数据恢复后将自动显示流量").font(.caption).foregroundStyle(Theme.muted)
                    Button("查看网络诊断") { model.openDiagnostics() }
                }
            }
            Panel(padding: 18) {
                VStack(spacing: 14) {
                    configurationRow("默认出口", icon: "arrow.up.right.circle",
                                     value: status.egress == "direct" ? "本机直连" : status.proxy ?? "未配置",
                                     action: "配置代理源") { sheet = .proxy }
                    Divider()
                    configurationRow("设备接入", icon: "network",
                                     value: status.accessMode == "hotspot" ? "Wi-Fi 热点" : "局域网旁路由",
                                     action: "接入指南") {
                    model.deviceTab = model.status?.accessMode == "hotspot" ? "wifi" : "gateway"
                    model.selectedSection = .devices
                }
                    Divider()
                    configurationRow("分流规则", icon: "list.bullet.rectangle",
                                     value: status.routing.map { "\($0.count) 条" } ?? "暂不可用",
                                     action: "查看规则") { model.rulesTab = "rules"; model.selectedSection = .rules }
                }
            }
        }
    }

    private func configurationRow(_ title: String, icon: String, value: String, action: String,
                                  perform: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(Theme.cyan).frame(width: 18)
            Text(title).font(.system(size: 13, weight: .medium)).frame(width: 90, alignment: .leading)
            Text(value).foregroundStyle(Theme.muted).textSelection(.enabled)
            Spacer()
            Button(action, action: perform)
        }
    }

    private func summary(showControls: @escaping () -> Void) -> some View {
        HStack(spacing: 16) {
            Panel(padding: 18, accent: Theme.cyan) { NetworkThroughputSummary(showControls: showControls) }
            Panel(padding: 18) {
                VStack(spacing: 13) {
                    HStack(spacing: 20) {
                        Button { model.openDiagnostics() } label: {
                            NetworkGlobalHealthSummary().contentShape(Rectangle())
                        }.buttonStyle(.plain).help("查看网络诊断")
                        Divider().frame(height: 72)
                        Button { model.deviceTab = "devices"; model.selectedSection = .devices } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    Text("活跃设备")
                                    Image(systemName: "arrow.up.right")
                                }.font(.system(size: 12)).foregroundStyle(Theme.muted)
                                Text(model.stats == nil ? "—" : "\(model.activeDeviceCount) 台")
                                    .font(.system(size: 23, weight: .bold, design: .rounded))
                                Text("最近 10 分钟").font(.caption).foregroundStyle(Theme.muted)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    Divider()
                    trafficComposition
                }.frame(height: 162)
            }.frame(width: 404)
        }
    }

    private var trafficComposition: some View {
        let t = trafficSummary
        let ratio = t.total > 0 ? Double(t.proxy) / Double(t.total) : 0
        let direct = t.total > 0 ? Double(t.direct) / Double(t.total) : 0
        return HStack(spacing: 13) {
            ZStack {
                Circle().stroke(Theme.border, lineWidth: 6)
                Circle().trim(from: 0, to: ratio).stroke(Theme.cyan, lineWidth: 6)
                Circle().trim(from: ratio, to: min(1, ratio + direct)).stroke(Theme.blue, lineWidth: 6)
            }.rotationEffect(.degrees(-90)).frame(width: 39, height: 39).padding(3)
            trafficMetric("本季度流量", t.total, Theme.text)
            Spacer()
            trafficMetric(t.total > 0 ? "代理  \(Int((ratio * 100).rounded()))%" : "代理", t.proxy, Theme.cyan)
            Spacer()
            trafficMetric("直连", t.direct, Theme.blue)
        }.help("按本季度已保留的网关流量记录统计。" + (t.unclassified > 0 ? "另有 \(shortBytes(t.unclassified)) 历史流量未标注出口。" : ""))
    }

    private func trafficMetric(_ title: String, _ bytes: Int64, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(Theme.muted)
            Text(trafficSummary.hasData ? shortBytes(bytes) : "—")
                .font(.system(size: 16, weight: .bold, design: .rounded)).foregroundStyle(color)
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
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

private struct NetworkThroughputSummary: View {
    @EnvironmentObject private var model: AppModel
    let showControls: () -> Void
    @State private var cursor: Double?

    var body: some View {
        let end = Date()
        let points = (model.stats?.relay.traffic ?? []).filter { (0...60).contains(end.timeIntervalSince($0.at)) }
        let sample = cursor.flatMap { fraction -> TrafficPoint? in
            let time = end.addingTimeInterval(60 * (fraction - 1))
            return points.min { abs($0.at.timeIntervalSince(time)) < abs($1.at.timeIntervalSince(time)) }
        }
        let value = sample ?? points.last
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 30) {
                rate("下载", value?.down, "arrow.down", Theme.cyan)
                rate("上传", value?.up, "arrow.up", Theme.upload)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 8) {
                    Button(action: showControls) {
                        Label("出口与组件", systemImage: "arrow.down").font(.callout)
                    }.buttonStyle(.plain).foregroundStyle(Theme.cyan)
                    Text(sample.map { $0.at.formatted(date: .omitted, time: .standard) } ?? "最近 60 秒")
                        .monospacedDigit().font(.caption).foregroundStyle(Theme.muted)
                }
            }
            Chart {
                ForEach(points) { point in
                    AreaMark(x: .value("时间", point.at), y: .value("下载", Double(point.down) / 5))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(LinearGradient(colors: [Theme.cyan.opacity(0.36), Theme.cyan.opacity(0.02)],
                                                        startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("时间", point.at), y: .value("下载", Double(point.down) / 5), series: .value("方向", "下载"))
                        .interpolationMethod(.monotone).foregroundStyle(Theme.cyan)
                        .lineStyle(StrokeStyle(lineWidth: 2.4))
                    LineMark(x: .value("时间", point.at), y: .value("上传", Double(point.up) / 5), series: .value("方向", "上传"))
                        .interpolationMethod(.monotone).foregroundStyle(Theme.upload)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                if let sample {
                    RuleMark(x: .value("采样", sample.at)).foregroundStyle(Theme.muted)
                    PointMark(x: .value("时间", sample.at), y: .value("下载", Double(sample.down) / 5)).foregroundStyle(Theme.cyan)
                    PointMark(x: .value("时间", sample.at), y: .value("上传", Double(sample.up) / 5)).foregroundStyle(Theme.upload)
                }
            }
            .chartXScale(domain: end.addingTimeInterval(-60)...end)
            .chartXAxis(.hidden).chartYAxis(.hidden).chartLegend(.hidden)
            .background {
                VStack(spacing: 0) { Divider(); Spacer(); Divider(); Spacer(); Divider() }.opacity(0.65)
            }
            .overlay {
                GeometryReader { proxy in
                    Color.clear.contentShape(Rectangle()).onContinuousHover { phase in
                        switch phase {
                        case let .active(location): cursor = location.x / max(1, proxy.size.width)
                        case .ended: cursor = nil
                        }
                    }
                }
                if points.isEmpty { Text("等待流量采样").font(.caption).foregroundStyle(Theme.muted) }
            }
            HStack { Text("60 秒前"); Spacer(); Text("30 秒前"); Spacer(); Text("现在") }
                .font(.system(size: 10)).foregroundStyle(Theme.muted)
        }.frame(height: 162)
    }

    private func rate(_ title: String, _ bytes: Int64?, _ icon: String, _ color: Color) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 16, weight: .bold)).foregroundStyle(color)
                .frame(width: 36, height: 36).background(color.opacity(0.13), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(Theme.muted)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(bytes.map { shortBytes($0 / 5) } ?? "—")
                        .font(.system(size: 27, weight: .bold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.65)
                    Text("/s").font(.callout).foregroundStyle(Theme.muted)
                }
            }
        }
    }
}

import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

struct ConnectionsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.networkPageActive) private var isActive
    @State private var search = ""
    @State private var outcomeFilter = "全部"
    @State private var deviceFilter = "全部设备"
    @State private var routeFilter = "全部出口"
    @State private var unresolvedOnly = false
    @State private var paused = false
    @State private var frozenRecords: [ConnectionInfo] = []
    @State private var projection = ConnectionListProjection(records: [])

    private var filter: ConnectionListFilter {
        ConnectionListFilter(search: search, outcome: outcomeFilter, device: deviceFilter,
                             route: routeFilter, unresolvedOnly: unresolvedOnly)
    }
    private func refreshProjection(_ stats: RuntimeStats?, force: Bool = false) {
        guard isActive else { return }
        let records: [ConnectionInfo]
        if paused {
            guard force else { return }
            records = frozenRecords
        } else {
            records = (stats?.relay.active ?? []) + (stats?.relay.recent ?? [])
        }
        let labels = Dictionary(uniqueKeysWithValues: Set(records.map(\.srcIP)).map {
            ($0, model.effectiveDeviceLabel(for: $0))
        })
        projection = ConnectionListProjection(records: records, filter: filter, labels: labels)
    }
    private func togglePause() {
        if paused {
            paused = false
            frozenRecords = []
            refreshProjection(model.stats, force: true)
        } else {
            frozenRecords = (model.stats?.relay.active ?? []) + (model.stats?.relay.recent ?? [])
            paused = true
            refreshProjection(model.stats, force: true)
        }
    }

    @State private var inspected: ConnectionInfo?
    private var hasFilters: Bool { filter != ConnectionListFilter() }

    private func resetFilters() {
        let base = ConnectionListFilter()
        search = base.search
        outcomeFilter = base.outcome
        deviceFilter = base.device
        routeFilter = base.route
        unresolvedOnly = base.unresolvedOnly
    }

    private var filters: some View {
        let options = projection.devices.map { ip in
            (ip, model.effectiveDeviceLabel(for: ip).nonEmpty.map { "\($0) · \(ip)" } ?? ip)
        }
        return HStack(spacing: 12) {
            ConsoleSearch(placeholder: "设备、服务或域名", text: $search)
            StudioSelect(title: "设备", selection: $deviceFilter, options: [("全部设备", "全部设备")] + options, compact: true)
                .frame(width: 158)
            StudioSelect(title: "出口", selection: $routeFilter,
                         options: ["全部出口","代理","直连","拒绝"].map { ($0, $0) }, compact: true)
                .frame(width: 104)
            Toggle("仅未解析域名", isOn: $unresolvedOnly).toggleStyle(.checkbox).font(.callout)
                .help("设备直接连接 IP，或缺少 DNS 映射时，无法还原域名。")
            Button("重置", action: resetFilters).disabled(!hasFilters)
        }
    }

    private var outcomes: some View {
        let choices: [(String, Color)] = [
            ("全部", Theme.cyan), ("等待响应", Theme.muted), ("活跃", Theme.cyan), ("成功", Theme.lime),
            ("无数据", Theme.muted), ("失败", Theme.yellow), ("拒绝", Theme.coral), ("出口回退", Theme.yellow)
        ]
        return HStack(spacing: 0) {
            ForEach(choices, id: \.0) { key, color in
                OutcomeChip(label: key == "成功" ? "已响应" : key, count: projection.counts[key, default: 0],
                            color: color, selected: outcomeFilter == key) { outcomeFilter = key }
            }
        }
        .padding(5)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.radius))
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.border))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            Text("\(projection.connections.count) 条\(paused ? " · 已暂停" : "")")
                .foregroundStyle(paused ? Theme.yellow : Theme.muted)
            Divider().frame(height: 13)
            Text("整体响应率 \(projection.responseRate)").foregroundStyle(Theme.text)
                .help("在设备、出口和搜索条件内，已收到数据且未拒绝的连接占全部记录的比例。包含等待响应的记录，切换结果分类不改变该比例。")
            Spacer()
            Text("点按目标查看详情，右键设置分流").foregroundStyle(Theme.muted)
            FallbackLearningBadge()
        }.font(.caption).monospacedDigit()
    }

    @ViewBuilder private var emptyState: some View {
        if projection.connections.isEmpty {
            VStack(spacing: 12) {
                EmptyTelemetry(icon: "waveform.path.ecg", text: hasFilters ? "没有匹配的连接"
                    : paused ? "列表已暂停" : !model.isRunning ? "核心启动后可查看流量记录"
                    : model.stats == nil ? "暂时无法读取流量记录" : "等待设备发起网络连接")
                if hasFilters { Button("清除筛选", action: resetFilters) }
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WorkspaceTitle(title: "流量记录", detail: "") {
                if outcomeFilter == "失败", search.isEmpty, let top = projection.frequentFailure {
                    Button { search = top.host } label: {
                        Label("失败最多 · \(top.host)  \(top.count) 次", systemImage: "magnifyingglass")
                            .lineLimit(1).truncationMode(.middle).frame(maxWidth: 315, alignment: .trailing)
                            .foregroundStyle(Theme.yellow)
                    }.buttonStyle(.plain).help("搜索 \(top.host) 的失败记录")
                }
                HStack(spacing: 6) {
                    Circle().fill(paused ? Theme.yellow : model.stats != nil ? Theme.lime : Theme.muted).frame(width: 7, height: 7)
                    Text(paused ? "已冻结 \(frozenRecords.count) 条记录" : model.stats == nil ? "等待数据" : "实时更新")
                        .font(.callout).foregroundStyle(Theme.muted)
                }
                Button(action: togglePause) {
                    Label(paused ? "继续刷新" : "暂停刷新", systemImage: paused ? "play.fill" : "pause.fill")
                }.buttonStyle(StudioButtonStyle(primary: paused))
                    .help("仅暂停列表刷新，核心继续转发流量")
            }
            outcomes
            filters
            if projection.connections.isEmpty {
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.panel, in: RoundedRectangle(cornerRadius: Theme.radius))
            } else {
                // Start at the top when the query changes. Keep the native table
                // and its scroll position during periodic telemetry refreshes.
                connectionTable.id(projection.filter)
            }
            footer
        }
        .padding(.horizontal, 22).padding(.vertical, 16)
        .sheet(item: $inspected) { item in
            ConnectionDetailSheet(item: item)
        }
        .background(Theme.canvasBackground)
        .onAppear { refreshProjection(model.stats, force: true) }
        .onReceive(model.$snapshot.map(\.stats).dropFirst()) { refreshProjection($0) }
        .onChange(of: filter) { _ in refreshProjection(model.stats, force: true) }
        .onChange(of: model.deviceLabels) { _ in refreshProjection(model.stats, force: true) }
        .onChange(of: model.autoDeviceLabels) { _ in refreshProjection(model.stats, force: true) }
        .onChange(of: isActive) { active in
            if active { refreshProjection(model.stats, force: true) }
        }
    }

    private var connectionTable: some View {
        Table(projection.connections) {
            TableColumn("时间") { item in
                Text(item.startedAt.formatted(date: .omitted, time: .standard))
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Theme.muted)
            }.width(66)
            TableColumn("设备 / 接入") { item in
                let label = model.effectiveDeviceLabel(for: item.srcIP).nonEmpty
                let ingress = NetworkIngress.resolve(item, hotspot: model.stats?.hotspot).title
                VStack(alignment: .leading, spacing: 2) {
                    Text(label ?? item.srcIP).font(.callout.weight(.medium))
                    Text(label == nil ? ingress : "\(item.srcIP) · \(ingress)")
                        .font(.caption).foregroundStyle(Theme.muted)
                }.lineLimit(1).help("\(item.srcIP) · \(ingress)\(model.isAutoLabeled(item.srcIP) ? " · 自动识别" : "")")
            }.width(min: 100, ideal: 125)
            TableColumn("目标 / 服务") { item in
                Button { inspected = item } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(endpoint(item)).font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Theme.cyan).truncationMode(.middle)
                        Text("\(item.isUDP ? "UDP" : "TCP") · \(item.service)")
                            .font(.caption).foregroundStyle(Theme.muted)
                    }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help("\(endpoint(item)) · 查看连接详情")
                .contextMenu { routingActions(for: item) }
            }.width(min: 122, ideal: 155)
            TableColumn("出口") { item in
                let chainName = chainedUpstreamName(for: item)
                let badgeText: String = {
                    if item.fallback && !item.rejected {
                        return item.viaProxy ? "回退代理" : "回退直连"
                    }
                    if item.rejected { return "REJECT" }
                    if let chainName { return "链式·\(chainName)" }
                    return item.viaProxy ? "PROXY" : "DIRECT"
                }()
                let badgeTint: Color = item.rejected
                    ? Theme.coral
                    : (item.fallback || chainName != nil ? Theme.yellow : (item.viaProxy ? Theme.cyan : Theme.lime))
                Menu {
                    routingActions(for: item)
                } label: {
                    Text(badgeText)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(badgeTint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(badgeTint.opacity(0.14))
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(badgeTint.opacity(0.32), lineWidth: 0.7))
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .menuStyle(.borderlessButton)
                .tint(badgeTint)
                .fixedSize()
                .disabled(model.isBusy || ConnectionRoutingShortcut(host: item.dstHost) == nil)
                .help(routingHelp(for: item))
            }.width(92)
            TableColumn("首响应") { item in
                if let ms = item.responseMS, ms > 0 {
                    Text("\(ms) ms")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(ms < 200 ? Theme.lime : (ms < 800 ? Theme.cyan : Theme.yellow))
                } else {
                    Text("--")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Theme.muted)
                }
            }.width(55)
            TableColumn("结果") { item in
                HStack(spacing: 6) {
                    Circle().fill(outcomeColor(item.outcome)).frame(width: 6, height: 6)
                    if case .failed(let reason) = item.outcome {
                        Text("失败").help(reason)
                            .foregroundStyle(outcomeColor(item.outcome))
                            .lineLimit(1)
                    } else {
                        Text(item.outcome.label)
                            .foregroundStyle(outcomeColor(item.outcome))
                            .lineLimit(1)
                    }
                }
                .help(outcomeHelp(item.outcome))
            }.width(min: 58, ideal: 70)
            TableColumn("流量") { item in
                let total = item.up + item.down
                Text(shortBytes(total))
                    .font(.callout).monospacedDigit().minimumScaleFactor(0.85)
            }.width(67)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.panel)
        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.border, lineWidth: Theme.borderWidth))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
        .environment(\.defaultMinListRowHeight, 42)

    }

    @ViewBuilder
    private func routingActions(for connection: ConnectionInfo) -> some View {
        let hostClean = connection.dstHost.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        Button {
            model.copyToClipboard(hostClean, label: "目标域名")
        } label: {
            Label("复制目标域名", systemImage: "doc.on.doc")
        }
        Button {
            let time = connection.startedAt.formatted(date: .omitted, time: .standard)
            let exitLabel: String = {
                if connection.rejected { return "REJECT" }
                if let chain = chainedUpstreamName(for: connection) { return "CHAIN:\(chain) (\(connection.proxyEndpoint ?? ""))" }
                return connection.viaProxy ? "PROXY (\(connection.proxyEndpoint ?? ""))" : "DIRECT"
            }()
            let ms = connection.responseMS.map { "\($0)ms" } ?? "--"
            let detail = "[\(time)] \(connection.srcIP) -> \(hostClean):\(connection.dstPort) | \(exitLabel) | \(connection.outcome.label) | 首响应 \(ms) | 流量 \(bytes(connection.up + connection.down))"
            model.copyToClipboard(detail, label: "连接详情")
        } label: {
            Label("复制连接详情", systemImage: "list.clipboard")
        }
        Divider()
        if let shortcut = ConnectionRoutingShortcut(host: connection.dstHost) {
            ForEach(ConnectionRouteAction.allCases, id: \.rawValue) { action in
                Button {
                    Task { await model.setConnectionRoute(connection, action: action) }
                } label: {
                    Label("设为\(action.title)", systemImage: shortcut.action(in: model.status?.routing ?? []) == action
                          ? "checkmark" : (action == .direct ? "arrow.right" : "arrow.triangle.branch"))
                }
                .disabled(model.isBusy)
            }
        } else {
            Text("未解析出域名，请在配置规则中管理 IP 分流")
        }
    }

    private func routingHelp(for connection: ConnectionInfo) -> String {
        let epDetail = connection.viaProxy ? (connection.proxyEndpoint?.nonEmpty.map { "当前出口：\($0)。" } ?? "") : ""
        guard let shortcut = ConnectionRoutingShortcut(host: connection.dstHost) else {
            return "\(epDetail)当前记录没有可保存的域名，不会把 IP 地址误存为域名规则。"
        }
        let fallbackDetail = connection.fallback && !connection.rejected
            ? (connection.viaProxy ? "此连接已自动降级到主代理。" : "此连接由代理回退到直连。") : ""
        return "\(epDetail)\(fallbackDetail)点击切换并为 \(shortcut.host) 保存精确域名规则，不包含端口或子域名。适用于所有设备的新连接；设备策略仍优先，已有连接不变。"
    }

    private func outcomeColor(_ outcome: ConnectionOutcome) -> Color {
        switch outcome {
        case .active: return Theme.cyan
        case .waiting: return Theme.muted
        case .success: return Theme.lime
        case .noData: return Theme.muted
        case .failed: return Theme.yellow
        case .rejected: return Theme.coral
        }
    }

    private func outcomeHelp(_ outcome: ConnectionOutcome) -> String {
        switch outcome {
        case .active: return "连接进行中，已收到目标响应"
        case .waiting: return "尚未收到目标响应，不计为成功"
        case .success: return "收到目标端数据；不代表 HTTPS 页面或业务成功"
        case .noData: return "连接建立但没有数据传输，可能被远端关闭"
        case .failed(let reason): return "连接失败：\(reason)。HTTPS 加密流量无法看到 404/502 等应用层状态码"
        case .rejected: return "被分流规则拒绝"
        }
    }
}

struct ConnectionDetailSheet: View {
    @EnvironmentObject private var model: AppModel
    let item: ConnectionInfo

    var body: some View {
        SheetFrame(title: "连接详情", sizing: .records) {
            HStack(spacing: 12) {
                Image(systemName: "desktopcomputer").foregroundStyle(Theme.cyan)
                Text(item.srcIP).lineLimit(1)
                Image(systemName: item.rejected ? "xmark.circle" : "arrow.right").foregroundStyle(Theme.muted)
                Text(item.dstHost).lineLimit(1).truncationMode(.middle)
                Spacer()
                StudioTag(text: item.outcome.label)
            }.font(.headline).padding(14).background(Theme.soft, in: RoundedRectangle(cornerRadius: 12))
            detail("设备", item.srcIP)
            detail("接入方式", NetworkIngress.resolve(item, hotspot: model.stats?.hotspot).title)
            detail("服务", item.service)
            detail("目标", endpoint(item))
            detail("协议", item.isUDP ? "UDP" : "TCP")
            detail("出口", routeDescription(item))
            Divider()
            detail("开始", item.startedAt.formatted(date: .abbreviated, time: .standard))
            if let end = item.endedAt { detail("结束", end.formatted(date: .abbreviated, time: .standard)) }
            detail("首响应", item.responseMS.map { "\($0) ms" } ?? "—")
            detail("流量", "↓ \(bytes(item.down))    ↑ \(bytes(item.up))")
            detail("结果", item.outcome.label)
            if !item.failure.isEmpty { detail("失败原因", item.failure) }
        }
    }

    private func routeDescription(_ item: ConnectionInfo) -> String {
        if item.rejected { return "拒绝" }
        let route = chainedUpstreamName(for: item).map { "链式 · \($0)" } ?? (item.viaProxy ? "代理" : "直连")
        return [item.fallback ? "出口回退" : nil, route, item.proxyEndpoint?.nonEmpty].compactMap { $0 }.joined(separator: " · ")
    }

    private func detail(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(Theme.muted).frame(width: 72, alignment: .leading)
            Text(value).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Spacer()
            CopyButton(value: value, label: title)
        }
    }
}

private func endpoint(_ item: ConnectionInfo) -> String {
    let host = item.dstHost.trimmingCharacters(in: CharacterSet(charactersIn: "."))
    return host.contains(":") && !host.hasPrefix("[") ? "[\(host)]:\(item.dstPort)" : "\(host):\(item.dstPort)"
}

private func chainedUpstreamName(for connection: ConnectionInfo) -> String? {
    guard connection.viaProxy, let ep = connection.proxyEndpoint?.nonEmpty else { return nil }
    guard let range = ep.range(of: " · ") else { return nil }
    let name = String(ep[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
    return name.isEmpty ? nil : name
}

struct OutcomeChip: View {
    @Environment(\.consolePalette) private var palette
    let label: String
    let count: Int
    let color: Color
    let selected: Bool
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 7, height: 7)
                    Text(label).font(.system(size: 12, weight: .medium))
                        .foregroundStyle(selected ? palette.text : palette.muted)
                }
                Text("\(count)").font(.system(size: 23, weight: .bold, design: .rounded))
                    .monospacedDigit().foregroundStyle(selected ? color : palette.text)
            }
            .lineLimit(1).padding(.vertical, 10).padding(.horizontal, 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? color.opacity(0.14) : hovered ? palette.panelRaised : .clear,
                        in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(selected ? color.opacity(0.5) : .clear))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help("点击筛选\(label == "全部" ? "全部记录" : "「\(label)」的记录")")
    }
}

struct ProxyConfigSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var mode = "socks5"
    @State private var isSaving = false
    @State private var isTesting = false
    @State private var saveError: String?
    @State private var testResult: (ok: Bool, message: String)?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                EditorSymbol("network")
                VStack(alignment: .leading, spacing: 3) {
                    Text("网络出口").font(.system(size: 18, weight: .bold))
                    Text(activeExitSubtitle).font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer()
                StudioTag(text: exitState.title, tint: exitTint)
                Button { dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle()).accessibilityLabel("关闭").disabled(isSaving)
            }
            .padding(20)
            .background(Theme.panel)
            Divider().overlay(Theme.border)

            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("当前出口").fieldLabel()
                        Text(activeExitTitle)
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .lineLimit(1).minimumScaleFactor(0.72)
                    }
                    .frame(minWidth: 210, alignment: .leading)
                    Spacer(minLength: 0)
                    VStack(alignment: .leading, spacing: 5) {
                        Label("公网 IP", systemImage: "globe.asia.australia")
                            .font(.caption2).foregroundStyle(Theme.muted)
                        Text(exitIdentity?.ip ?? "待检测")
                            .font(.system(size: 15, weight: .semibold, design: .monospaced))
                            .lineLimit(1).truncationMode(.middle)
                            .textSelection(.enabled)
                            .help(exitIdentity?.ip ?? "待检测")
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Label("出口地区", systemImage: "mappin.and.ellipse")
                            .font(.caption2).foregroundStyle(Theme.muted)
                        Text(egressLocation(exitIdentity))
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                        if let isp = exitIdentity?.isp?.nonEmpty {
                            Text(isp).font(.caption2).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                    }
                }
                Divider().overlay(Theme.border)
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("出口方式").sectionLabel()
                        Text("代理填写 Clash / Mihomo / sing-box 的本机混合端口，保存后立即应用到新连接")
                            .font(.caption).foregroundStyle(Theme.muted)
                    }
                    HStack(alignment: .bottom, spacing: 12) {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("出口模式").fieldLabel()
                            StudioSelect(title:"出口模式",selection:$mode,options:[("direct","无代理 · 直连"),("socks5","SOCKS5 代理"),("http","HTTP CONNECT 代理")]).frame(width:190)
                        }
                        VStack(alignment: .leading, spacing: 7) {
                            Text("代理地址").fieldLabel()
                            TextField("127.0.0.1", text: $model.proxyHost)
                                .textFieldStyle(DarkFieldStyle())
                                .disabled(mode == "direct")
                        }
                        .opacity(mode == "direct" ? 0.4 : 1)
                        VStack(alignment: .leading, spacing: 7) {
                            Text("端口").fieldLabel()
                            TextField("7897", value: $model.proxyPort, format: .number.grouping(.never))
                                .textFieldStyle(DarkFieldStyle())
                                .frame(width: 96)
                                .disabled(mode == "direct")
                        }
                        .opacity(mode == "direct" ? 0.4 : 1)
                        Button {
                            testProxy()
                        } label: {
                            if isTesting {
                                ProgressView().controlSize(.small).frame(width: 60)
                            } else {
                                Label("测试代理", systemImage: "bolt.horizontal")
                            }
                        }
                        .buttonStyle(StudioButtonStyle())
                        .frame(height: 36)
                        .disabled(mode == "direct" || isTesting || isSaving)
                        .help("按当前填写的地址测试连通性，不会保存配置")
                    }
                    if let testResult {
                        Label(testResult.message, systemImage: testResult.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(testResult.ok ? Theme.lime : Theme.coral)
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider().overlay(Theme.border)
            HStack(spacing: 8) {
                if let saveError {
                    Label(saveError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(Theme.coral).lineLimit(2)
                }
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction).buttonStyle(StudioButtonStyle()).disabled(isSaving)
                Button {
                    apply()
                } label: {
                    if isSaving {
                        ProgressView().controlSize(.small).frame(width: 56)
                    } else {
                        Text(applyTitle)
                    }
                }
                .buttonStyle(ActionButtonStyle(tint: Theme.cyan))
                .disabled(isSaving || isTesting || model.isBusy || applyDisabled)
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            .background(Theme.panel)
        }
        .frame(width: 640, height: 400)
        .background(Theme.canvasBackground)
        .onAppear {
            mode = model.status?.egress == "proxy" ? model.proxyType : "direct"
        }
    }

    private var applyTitle: String {
        mode == "direct" ? "切换直连" : (model.isConfigured ? "应用代理" : "保存配置")
    }

    private var applyDisabled: Bool {
        mode == "direct" && model.status?.egress != "proxy"
    }

    private func apply() {
        saveError = nil
        isSaving = true
        Task {
            let ok: Bool
            if mode == "direct" {
                ok = await model.useDirectConnectionAsync()
            } else {
                model.proxyType = mode
                ok = await model.applyProxyAsync()
            }
            isSaving = false
            if ok { dismiss() } else { saveError = model.errorMessage ?? "应用失败，请检查配置" }
        }
    }

    private func testProxy() {
        testResult = nil
        isTesting = true
        Task {
            model.proxyType = mode
            testResult = await model.testProxyAsync()
            isTesting = false
        }
    }

    private var exitName: String { model.status?.egress == "proxy" ? "proxy" : "direct" }
    private var exitIdentity: EgressIdentity? { model.stats?.health(for: exitName)?.egressIdentity }
    private var exitState: NetworkExitCondition {
        if exitName == "proxy" && model.isProxyDown { return .unavailable }
        return NetworkGlobalHealth.condition(for: exitName, stats: model.stats, isRunning: model.isRunning)
    }
    private var exitTint: Color {
        switch exitState {
        case .healthy: return Theme.lime
        case .degraded, .unavailable: return Theme.coral
        case .unknown, .stopped: return Theme.muted
        }
    }

    private var activeExitTitle: String {
        model.status?.egress == "proxy"
            ? (model.status?.proxy?.nonEmpty ?? "代理未配置")
            : "DIRECT 直连"
    }

    private var activeExitSubtitle: String {
        guard model.status?.egress == "proxy" else { return "局域网流量不经过上游代理" }
        let count = model.status?.routing?.count ?? 0
        return count == 0 ? "尚未配置分流规则" : "已配置 \(count) 条规则；连接出口由设备策略与分流规则决定"
    }
}

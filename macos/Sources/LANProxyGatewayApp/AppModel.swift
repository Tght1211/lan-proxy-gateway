import AppKit
import Foundation

extension GatewayClient: GatewayReading {}

@MainActor
final class AppModel: ObservableObject {
    @Published var interfaceMode: InterfaceMode = InterfaceMode.restored(UserDefaults.standard.string(forKey: "interfaceMode")) {
        didSet { UserDefaults.standard.set(interfaceMode.rawValue, forKey: "interfaceMode") }
    }
    @Published private(set) var hotspotRates: [HotspotRatePoint] = []
    private var hotspotSampler = HotspotTrafficSampler()
    @Published var hotspot: HotspotStatus?
    @Published var hotspotError: String?
    @Published var hotspotOperation: String?
    @Published var hotspotActionError: String?

    var hotspotControlState: HotspotControlState {
        HotspotControlState.resolve(operation: hotspotOperation, error: hotspotActionError,
            desired: hotspot?.enabled == true, running: isRunning,
            hasStats: stats != nil, runtime: stats?.hotspot)
    }

    var hotspotControlDetail: String {
        switch hotspotControlState {
        case .off: return "发现 Wi-Fi 不代表已接管。点击开启后，游戏机流量才会按本 App 的规则转发。"
        case .enabling: return "正在更新并重启后台核心。若系统弹出管理员授权，请完成授权；不要重复点击。"
        case .stopping: return "正在撤销接管。系统 Wi-Fi 共享会保留，可继续提供普通网络。"
        case .verifying: return "正在读取运行中核心的确认结果，保存配置并不代表已经生效。"
        case .enabled: return "后台核心已确认流量接管。现在可连接热点，在游戏机上测试网络。"
        case .waiting: return stats?.hotspot?.message ?? hotspot?.message ?? "等待共享网络和核心准备就绪。"
        case .needsCoreUpdate: return "配置已保存，但运行中的旧核心不支持热点状态。点击「更新核心并开启接管」完成更新。"
        case .unavailable: return "核心尚未运行或状态接口不可用，不能确认已开启。请重试；不要把 Wi-Fi 已连接当作代理已生效。"
        case .failed: return hotspotActionError ?? stats?.hotspot?.message ?? "请重试并检查核心日志。"
        }
    }
    @Published private(set) var snapshot = GatewaySnapshot.loading
    var status: GatewayStatus? { snapshot.status }
    var stats: RuntimeStats? { snapshot.stats }
    @Published var settingsCategory = "features"
    @Published var rulesTab = "rules"
    @Published var deviceTab = ""
    @Published var showQuickNavigation = false

    func navigate(to destination: ConsoleDestination) {
        showQuickNavigation = false
        switch destination.section {
        case .rules: rulesTab = destination.tab
        case .devices: deviceTab = destination.tab
        case .settings: settingsCategory = destination.tab
        default: break
        }
        selectedSection = destination.section
    }

    func openDiagnostics() {
        settingsCategory = "diagnostics"
        selectedSection = .settings
    }

    private var deviceActivity = NetworkDeviceActivity()

    var visibleDevices: [UsageAggregate] {
        (stats?.relay.devices ?? []).filter { deviceActivity.state(for: $0, at: Date()) != .hidden }
            .sorted {
                let a = deviceActivity.lastTraffic(for: $0) ?? .distantPast
                let b = deviceActivity.lastTraffic(for: $1) ?? .distantPast
                return a == b ? $0.name < $1.name : a > b
            }
    }
    func isDeviceInactive(_ device: UsageAggregate) -> Bool {
        deviceActivity.state(for: device, at: Date()) == .inactive
    }
    @Published var selectedSection: AppSection? = .overview
    @Published var proxyType = "socks5"
    @Published var proxyHost = "127.0.0.1"
    @Published var proxyPort = 7897
    @Published var logText = "正在读取日志..."
    @Published var serviceStatus = "正在检查..."
    @Published var isServiceInstalled = false
    @Published var deviceLabels: [String: String] = [:]
    @Published var autoDeviceLabels: [String: String] = [:]
    @Published var isBusy = false
    @Published var isTogglingLocalSystemProxy = false
    @Published var notice: String?
    @Published var errorMessage: String?
    @Published var natDiag: NATDiagResult?
    @Published var isNATDiagRunning = false
    @Published private(set) var httpProxyPassword: String?
    @Published var themeID: String = UserDefaults.standard.string(forKey: "appThemeID") ?? "graphite" {
        didSet { UserDefaults.standard.set(themeID, forKey: "appThemeID") }
    }

    let client = GatewayClient()
    private var timer: Timer?
    private let refreshQueue = GatewayRefreshQueue()
    private var isLiveScrolling = false
    private var didLoadProxyConfig = false
    private var noticeTask: Task<Void, Never>?
    private var cachedPasswordConfigPath: String?
    private var cachedPasswordConfigMtime: Date?
    private let deviceLabelsKey = "deviceLabels"
    init(initialSnapshot: GatewaySnapshot? = nil) {
        if let initialSnapshot {
            snapshot = initialSnapshot
            if let stats = initialSnapshot.stats {
                deviceActivity.ingest(stats.relay.devices, uptime: stats.uptimeSec, at: Date())
            }
            return
        }
        if let stored = UserDefaults.standard.dictionary(forKey: deviceLabelsKey) as? [String: String] {
            deviceLabels = stored
        }
        NotificationCenter.default.addObserver(forName: NSScrollView.willStartLiveScrollNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.isLiveScrolling = true }
        }
        NotificationCenter.default.addObserver(forName: NSScrollView.didEndLiveScrollNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.isLiveScrolling = false }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isLiveScrolling, !self.isBusy else { return }
                await self.refresh(silent: true, periodic: true)
            }
        }
        Task {
            await refresh(silent: true)
        }
    }

    deinit {
        timer?.invalidate()
        noticeTask?.cancel()
    }

    var isRunning: Bool { status?.running == true }
    var isConfigured: Bool { status?.configured == true }
    var activeDeviceCount: Int {
        visibleDevices.filter { !isDeviceInactive($0) }.count
    }
    var proxyFailAction: String { snapshot.policy.rawValue }
    var isProxyDown: Bool { snapshot.proxyDown }
    var pendingLearningCount: Int {
        guard let fb = stats?.fallback else { return 0 }
        let ignored = Set(fb.ignored)
        return fb.candidates.filter { $0.count >= fb.threshold && !ignored.contains($0.host) }.count
    }
    var stoppedComponents: [ComponentHealth] { snapshot.stoppedComponents }
    var isProxyHealthy: Bool? {
        if isProxyDown { return false }
        return stats?.recentProbe(for: "proxy")?.ok
    }
    var localSystemProxy: LocalSystemProxyStatus? {
        stats?.localSystemProxy ?? status?.localSystemProxy
    }
    var isLocalSystemProxyEnabled: Bool {
        localSystemProxy?.enabled == true
    }
    var localSystemProxyConflict: String? {
        guard let lp = localSystemProxy, lp.conflict == true, let cur = lp.current?.nonEmpty else { return nil }
        return cur
    }
    var localSystemProxyPort: Int {
        localSystemProxy?.port ?? status?.httpProxy?.port ?? 17894
    }
    var localSystemProxyPortText: String {
        String(localSystemProxyPort)
    }
    var isLocalProxyCoreOutdated: Bool {
        isRunning && stats != nil && stats?.localSystemProxy == nil
    }
    var isLocalSystemProxyGuardEnabled: Bool {
        localSystemProxy?.guardEnabled ?? true
    }
    var clashSubscriptionLinks: ClashSubscriptionLinks? {
        guard let hp = status?.httpProxy, hp.enabled else { return nil }
        return ClashSubscriptionLinks.build(
            httpProxy: hp,
            lanAddress: status?.gateway.localIP.nonEmpty,
            password: httpProxyPassword
        )
    }
    var isLocalSystemProxyDesired: Bool {
        localSystemProxy?.desired ?? (status?.httpProxy?.enabled == true)
    }
    var shouldShowLocalProxyConflictBanner: Bool {
        guard isRunning, let lp = localSystemProxy, lp.supported else { return false }
        if lp.repeatedConflict == true { return true }
        return lp.desired == true && !lp.enabled
    }

    func setLocalSystemProxy(_ enabled: Bool) async {
        guard !isTogglingLocalSystemProxy else { return }
        if enabled && !isRunning {
            errorMessage = "请先启动网关核心，再开启本机系统代理。"
            return
        }
        isTogglingLocalSystemProxy = true
        errorMessage = nil
        defer { isTogglingLocalSystemProxy = false }
        do {
            if isRunning, let st = status {
                let updated = try await client.setLocalSystemProxy(
                    enabled: enabled,
                    apiPort: st.ports.api,
                    configFile: st.configFile
                )
                let port = updated.port ?? localSystemProxyPort
                showNotice(updated.enabled ? "已开启本机系统代理 (127.0.0.1:\(port))" : "已关闭本机系统代理")
            } else if !enabled {
                _ = try await client.disableLocalSystemProxyFallback()
                showNotice("已关闭本机系统代理")
            }
            await refresh(silent: true)
        } catch {
            errorMessage = error.localizedDescription
            await refresh(silent: true)
        }
    }

    func setLocalSystemProxyGuard(_ enabled: Bool) async {
        guard !isTogglingLocalSystemProxy else { return }
        isTogglingLocalSystemProxy = true
        errorMessage = nil
        defer { isTogglingLocalSystemProxy = false }
        do {
            if isRunning, let st = status {
                _ = try await client.setLocalSystemProxy(
                    guardEnabled: enabled,
                    apiPort: st.ports.api,
                    configFile: st.configFile
                )
            } else {
                _ = try await client.setLocalSystemProxyGuardFallback(enabled)
            }
            showNotice(enabled ? "已开启系统代理定时守卫（每 15 秒检测防抢占）" : "已关闭系统代理定时守卫")
            await refresh(silent: true)
        } catch {
            errorMessage = error.localizedDescription
            await refresh(silent: true)
        }
    }

    func refresh(silent: Bool = false, periodic: Bool = false) async {
        await refreshQueue.run(periodic: periodic) {
            let next = await GatewaySnapshot.read(from: client)
            if let runtime = next.stats {
                deviceActivity.ingest(runtime.relay.devices, uptime: runtime.uptimeSec, at: Date())
                updateHotspotRates(runtime)
            } else {
                hotspotSampler.reset()
                if !hotspotRates.isEmpty { hotspotRates = [] }
            }
            snapshot = next
            recomputeAutoDeviceLabels()
            guard let latest = next.status else { return }
            loadProxyConfigIfNeeded(from: latest)
            refreshHTTPProxyPassword(from: latest)
            if selectedSection == .settings && settingsCategory == "logs" {
                let latestLog = await client.readLog(path: latest.logFile)
                if latestLog != logText { logText = latestLog }
            }
        }
        if !silent && snapshot.issue == nil { showNotice("状态已刷新") }
    }

    private func refreshHTTPProxyPassword(from status: GatewayStatus) {
        guard let hp = status.httpProxy, hp.auth == "basic", hp.passwordSet, !status.configFile.isEmpty else {
            if httpProxyPassword != nil { httpProxyPassword = nil }
            cachedPasswordConfigPath = nil
            cachedPasswordConfigMtime = nil
            return
        }
        let attrs = try? FileManager.default.attributesOfItem(atPath: status.configFile)
        let mtime = attrs?[.modificationDate] as? Date
        if cachedPasswordConfigPath == status.configFile,
           let mtime, mtime == cachedPasswordConfigMtime {
            return
        }
        let loaded = LocalHTTPProxyCredentialReader.readPassword(fromConfigFile: status.configFile)
        cachedPasswordConfigPath = status.configFile
        cachedPasswordConfigMtime = mtime
        if httpProxyPassword != loaded {
            httpProxyPassword = loaded
        }
    }

    private func updateHotspotRates(_ runtime: RuntimeStats) {
        guard let network = runtime.hotspot, network.applied, let history = runtime.usageHistory else {
            hotspotSampler.reset(); hotspotRates = []; return
        }
        let day = usageDate()
        let rows = hotspotUsage(history, network: network, date: day)
        hotspotSampler.record(key: "\(network.cidr)|\(day)", at: Date(),
                              up: rows.reduce(0) { $0 + $1.up }, down: rows.reduce(0) { $0 + $1.down },
                              uptime: Int64(runtime.uptimeSec))
        hotspotRates = hotspotSampler.points
    }

    func refreshHotspot() async {
        do {
            hotspot = try await client.hotspotStatus()
            hotspotError = nil
        } catch {
            hotspot = nil
            hotspotError = error.localizedDescription
        }
    }

    func configureHotspot(_ action: String) async {
        guard !isBusy else { return }
        isBusy = true
        hotspotOperation = action
        hotspotActionError = nil
        errorMessage = nil
        defer { isBusy = false; hotspotOperation = nil }
        do {
            _ = try await client.configureHotspot(action)
            hotspotOperation = "verify"
            var confirmed = false
            // Verify the running process, not just the config written by the CLI.
            for _ in 0..<12 {
                await refresh(silent: true)
                if let latest = status, let live = stats {
                    if let runtime = live.hotspot {
                        if action == "enable" && runtime.enabled && runtime.applied { confirmed = true }
                        if action == "disable" && !runtime.enabled && !runtime.applied { confirmed = true }
                    }
                    if action == "use-lan" && latest.accessMode != "hotspot" { confirmed = true }
                    if confirmed { break }
                }
                try await Task.sleep(nanoseconds: 1_000_000_000)
            }
            if confirmed {
                showNotice(action == "disable" ? "热点接管已停止" : "接入已确认生效")
            } else {
                throw GatewayClientError.commandFailed(stats?.hotspot?.message ?? "配置已保存，但后台核心没有确认接管结果。可能仍在运行旧版核心；请重试更新，或查看核心日志。")
            }
        } catch {
            hotspotActionError = error.localizedDescription
        }
        await refreshHotspot()
    }

    func initializeAndStart() {
        guard status != nil else { return }
        perform("核心服务已启动") {
            if !self.isConfigured { _ = try await self.client.initialize() }
            return try await self.client.start()
        }
    }

    func stop() {
        perform("核心服务已停止") { try await self.client.stop() }
    }

    func restart() {
        perform("核心服务已重启") { try await self.client.restart() }
    }

    func applyProxy() {
        let host = proxyHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, (1...65535).contains(proxyPort) else {
            errorMessage = "请输入有效的代理地址和端口。"
            return
        }
        perform("代理出口已更新") {
            try await self.client.setProxy(type: self.proxyType, host: host, port: self.proxyPort)
        }
    }

    @discardableResult
    func applyProxyAsync() async -> Bool {
        let host = proxyHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, (1...65535).contains(proxyPort) else {
            errorMessage = "请输入有效的代理地址和端口。"
            return false
        }
        return await performAsync("代理出口已更新") {
            try await self.client.setProxy(type: self.proxyType, host: host, port: self.proxyPort)
        }
    }

    @discardableResult
    func useDirectConnectionAsync() async -> Bool {
        await performAsync("已切换为直连出口") { try await self.client.setDirect() }
    }

    func testProxyAsync() async -> (ok: Bool, message: String) {
        let host = proxyHost.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, (1...65535).contains(proxyPort) else {
            return (false, "请输入有效的代理地址和端口")
        }
        do {
            _ = try await client.testProxy(type: proxyType, host: host, port: proxyPort)
            return (true, "代理连通正常")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    func useDirectConnection() {
        perform("已切换为直连出口") { try await self.client.setDirect() }
    }

    func setProxyFailAction(_ action: String) async {
        let label: String
        switch action {
        case "reject": label = "故障时拒绝连接（防直连泄漏）"
        case "keep-proxy": label = "保持代理（不自动回退）"
        default: label = "故障时自动切换直连"
        }
        _ = await performAsync("代理兜底策略已设为：\(label)") {
            try await self.client.setProxyFailAction(action)
        }
    }

    func learningAction(_ action: String, host: String) async {
        _ = await performAsync("学习设置或记录已更新") { try await self.client.learningAction(action, host: host) }
    }

    func batchLearningAction(_ action: String, hosts: [String]) async {
        let unique = Array(NSOrderedSet(array: hosts).compactMap { $0 as? String })
        guard !unique.isEmpty, !isBusy else { return }
        isBusy = true
        notice = nil
        errorMessage = nil
        defer { isBusy = false }
        var succeeded = 0
        var lastError: String?
        for host in unique {
            do {
                _ = try await client.learningAction(action, host: host)
                succeeded += 1
            } catch {
                lastError = error.localizedDescription
            }
        }
        if succeeded > 0 {
            let verb = action == "accept" ? "已采纳" : "已撤销"
            showNotice("\(verb) \(succeeded) 条学习记录")
        }
        if let lastError, succeeded < unique.count {
            errorMessage = "部分处理失败（成功 \(succeeded)/\(unique.count)）：\(lastError)"
        }
        await refresh(silent: true)
    }

    func copyToClipboard(_ value: String, label: String? = nil) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
        if let label, !label.isEmpty {
            showNotice("已复制\(label)")
        } else {
            showNotice("已复制到剪贴板")
        }
    }

    func buildDiagnosticReport() -> String {
        var lines: [String] = []
        lines.append("=== LAN Proxy Gateway 诊断报告 ===")
        lines.append("运行状态: \(snapshot.summary)")
        if let issue = snapshot.issue { lines.append(issue.message) }
        if let st = status {
            let mode = st.accessMode == "hotspot" ? "Wi-Fi 热点" : "局域网旁路由"
            lines.append("接入模式: \(mode) | 网卡: \(st.gateway.interface) | 网关 IP: \(st.gateway.localIP) | 上级路由: \(st.gateway.router)")
            lines.append("IP 转发: \(st.gateway.ipForward ? "开启" : "关闭") | 出口模式: \(st.egress) | 上游代理: \(st.proxy ?? "无")")
            lines.append("代理故障策略: \(proxyFailAction) | QUIC 拦截: \(st.quicBlock ? "开" : "关")")
            lines.append("DNS: \(st.dns.enabled ? "开" : "关") (端口 \(st.dns.port), Fake-IP: \(st.dns.fakeIP ? "开" : "关"), 劫持: \(st.dns.hijack ? "开" : "关"))")
            if let hp = st.httpProxy {
                lines.append("局域网 HTTP/PAC: \(hp.enabled ? "开" : "关") (端口 \(hp.port), 认证: \(hp.auth))")
            }
            if let lp = localSystemProxy {
                let lpDesc = lp.enabled ? "已开启 (127.0.0.1:\(lp.port ?? localSystemProxyPort))" : (lp.conflict == true ? "未开启（外部接管: \(lp.current ?? "未知")）" : "未开启")
                lines.append("本机系统代理: \(lpDesc)")
            }
            lines.append("分流规则数: \(st.routing?.count ?? 0)")
        }
        if let rt = stats {
            lines.append("运行时长: \(rt.uptimeSec)s | 活跃设备: \(activeDeviceCount) | 近期连接: \(rt.relay.recent.count)")
            for (exit, name) in [("proxy", "代理"), ("direct", "直连")] {
                guard let health = rt.health(for: exit) else { continue }
                let result = rt.recentProbe(for: exit).map { $0.ok ? "成功" : "失败" } ?? "暂无近期样本"
                lines.append(String(format: "%@探测: %@ (历史平均延迟 %.1fms, 可用率 %.1f%%, 连续失败 %d)", name, result, health.latencyMS, health.availability, health.failCount))
            }
            if let eh = rt.egressHealth {
                lines.append("全局代理熔断: \(eh.proxyDown ? snapshot.policy.label : "正常")")
                if !eh.actions.isEmpty {
                    lines.append("最近熔断日志: " + eh.actions.suffix(3).map(\.text).joined(separator: " ; "))
                }
            }
            if let comps = rt.components, !comps.isEmpty {
                lines.append("子组件状态: " + comps.map { "\($0.name)=\($0.running ? "OK" : "DOWN")(crash:\($0.crashes))" }.joined(separator: ", "))
            }
            if let tun = rt.hostTUN, tun.detected {
                lines.append("宿主机 TUN 共存: 检测到 \(tun.interface ?? "utun") | 有效 Fake-IP 网段: \(tun.effectiveFakeIPRange ?? "未知") | 自动避让: \(tun.autoShifted ? "是" : "实时反查兼容")")
            }
        }
        if let nat = natDiag {
            lines.append("NAT 诊断: \(nat.natType) (公网 IP: \(nat.externalIP.isEmpty ? "未知" : nat.externalIP), UPnP: \(nat.upnp.available ? "可用" : "未检测到"), 双重 NAT: \(nat.doubleNAT ? "是" : "否"))")
        }
        return lines.joined(separator: "\n")
    }

    var namedUpstreams: [NamedUpstreamStatus] {
        status?.upstreams ?? []
    }

    var upstreamGroups: [UpstreamGroupStatus] {
        status?.upstreamGroups ?? []
    }

    @discardableResult
    func saveUpstreams(_ upstreams: [NamedUpstreamInput]) async -> Bool {
        await performAsync("链式/扩展出口已更新") { try await self.client.setUpstreams(upstreams) }
    }

    @discardableResult
    func saveUpstreamGroups(_ groups: [UpstreamGroupInput]) async -> Bool {
        await performAsync("链式节点组已更新") { try await self.client.setUpstreamGroups(groups) }
    }

    @discardableResult
    func selectUpstreamGroupActive(group: String, member: String) async -> Bool {
        await performAsync("节点组「\(group)」已切换到 \(member)") {
            try await self.client.selectUpstreamGroupActive(group: group, member: member)
        }
    }

    @discardableResult
    func setUpstreamGroupEnabled(group: String, enabled: Bool) async -> Bool {
        let msg = enabled
            ? "已启用节点组「\(group)」"
            : "已关闭节点组「\(group)」，关联规则已主动降级走主代理"
        return await performAsync(msg) {
            try await self.client.setUpstreamGroupEnabled(group: group, enabled: enabled)
        }
    }

    @discardableResult
    func switchRoutingRules(from: String, to: String, label: String? = nil) async -> Bool {
        await performAsync(label ?? "已切换规则出口") {
            let res = try await self.client.switchRoutingRules(from: from, to: to)
            return "已切换 \(res.affected) 条规则（\(res.from) → \(res.to)）"
        }
    }

    @discardableResult
    func copyRoutingRules(from: String, to: String, group: String? = nil, label: String? = nil) async -> Bool {
        await performAsync(label ?? "已拷贝规则") {
            let res = try await self.client.copyRoutingRules(from: from, to: to, group: group)
            let skipped = res.skipped ?? 0
            return skipped > 0
                ? "已拷贝 \(res.affected) 条规则到 \(res.to)（跳过重复 \(skipped) 条）"
                : "已拷贝 \(res.affected) 条规则到 \(res.to)"
        }
    }

    func testUpstream(_ upstream: NamedUpstreamInput) async -> UpstreamTestResult {
        do {
            return try await client.testUpstream(upstream)
        } catch {
            return UpstreamTestResult(
                ok: false,
                name: upstream.name,
                via: upstream.via,
                viaEndpoint: nil,
                viaOK: nil,
                viaLatencyMS: nil,
                latencyMS: nil,
                egressIdentity: nil,
                error: error.localizedDescription
            )
        }
    }

    @discardableResult
    func applyRoutingRules(_ rules: [RoutingRule], expected: [RoutingRule]) async -> Bool {
        await performAsync("分流规则已更新") { try await self.client.setRoutingRules(rules, expected: expected) }
    }

    func setConnectionRoute(_ connection: ConnectionInfo, action: ConnectionRouteAction) async {
        guard let shortcut = ConnectionRoutingShortcut(host: connection.dstHost) else { return }
        var message = "\(shortcut.host) 已设为\(action.title)，规则适用于所有设备的新连接；已有连接不变。"
        if !deviceOverride(for: connection.srcIP).isEmpty {
            message += "当前设备另有设备策略，设备策略仍优先。"
        }
        _ = await performAsync(message) {
            try await self.client.setConnectionRoutingRule(shortcut, action: action)
        }
    }

    private func performAsync(_ success: String, operation: @escaping () async throws -> String) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        notice = nil
        errorMessage = nil
        defer { isBusy = false }
        do {
            _ = try await operation()
            showNotice(success)
            await refresh(silent: true)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func updateServiceStatus() {
        Task {
            let latest = (try? await client.serviceStatus()) ?? "未安装"
            serviceStatus = latest
            isServiceInstalled = latest != "未安装" && latest != "inactive"
        }
    }

    func runNATDiag() {
        guard let port = status?.ports.api, let configFile = status?.configFile else { return }
        isNATDiagRunning = true
        Task {
            do {
                natDiag = try await client.natDiag(apiPort: port, configFile: configFile)
            } catch {
                errorMessage = "NAT 诊断失败: \(error.localizedDescription)"
            }
            isNATDiagRunning = false
        }
    }

    func setServiceEnabled(_ enabled: Bool) {
        if enabled { installService() } else { uninstallService() }
    }

    func deviceLabel(for ip: String) -> String { deviceLabels[ip] ?? "" }

    // effectiveDeviceLabel prefers the user's manual label; otherwise the
    // traffic-inferred auto label (in-memory only, cleared when offline).
    func effectiveDeviceLabel(for ip: String) -> String {
        if let manual = deviceLabels[ip], !manual.isEmpty { return manual }
        if ip == "127.0.0.1" || ip == "::1" { return "本机 Mac" }
        return autoDeviceLabels[ip] ?? ""
    }

    func isAutoLabeled(_ ip: String) -> Bool {
        (deviceLabels[ip] ?? "").isEmpty && autoDeviceLabels[ip] != nil
    }

	func adaptiveDeviceState(for ip: String) -> DeviceAdaptiveState? {
		stats?.deviceAdaptive?.devices.first { $0.device == ip }
	}

    func deviceOverride(for ip: String) -> String {
        for rule in status?.routing ?? [] where rule.type == "src-ip" && rule.value == ip {
            return rule.action
        }
        return ""
    }

    func setDeviceOverride(_ ip: String, action: String) {
        guard let baseline = status?.routing else {
            errorMessage = "未读取到设备规则，请刷新后重试。"
            return
        }
        var rules = baseline
        rules.removeAll { $0.type == "src-ip" && $0.value == ip }
        if action == "proxy" || action == "direct" || action == "reject" {
            rules.insert(RoutingRule(type: "src-ip", value: ip, action: action, group: "设备开关"), at: 0)
        }
        Task {
            _ = await applyRoutingRules(rules, expected: baseline)
        }
    }

    private func recomputeAutoDeviceLabels() {
        guard let deviceGroups = stats?.relay.deviceServices, !deviceGroups.isEmpty else {
            if !autoDeviceLabels.isEmpty { autoDeviceLabels = [:] }
            return
        }
        let now = Date()
        let connections = (stats?.relay.active ?? []) + (stats?.relay.recent ?? [])
        var labels: [String: String] = [:]
        for group in deviceGroups {
            labels[group.device] = DeviceIdentification.label(connections: connections.filter { $0.srcIP == group.device }, services: group.services, at: now)
        }
        if labels != autoDeviceLabels { autoDeviceLabels = labels }
    }

    func setDeviceLabel(_ label: String, for ip: String) {
        let value = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { deviceLabels.removeValue(forKey: ip) } else { deviceLabels[ip] = value }
        UserDefaults.standard.set(deviceLabels, forKey: deviceLabelsKey)
    }

    func installService() {
        perform("开机自启已安装") { try await self.client.installService() }
    }

    func uninstallService() {
        perform("开机自启已移除") { try await self.client.uninstallService() }
    }

    @Published var isInstallingCLI = false
    @Published var cliNeedsCoreRestart = false

    func installCLI() {
        guard !isInstallingCLI else { return }
        isInstallingCLI = true
        Task {
            let ok = await performAsync("CLI 已安装到 /usr/local/bin/gateway") { try await self.client.installCLI() }
            isInstallingCLI = false
            if ok && isRunning { cliNeedsCoreRestart = true }
        }
    }

    func restartForNewCLI() {
        Task {
            let ok = await performAsync("核心服务已用新版本重启") { try await self.client.restart() }
            if ok { cliNeedsCoreRestart = false }
        }
    }

    func reloadLog() {
        guard let path = status?.logFile else { return }
        Task {
            let latestLog = await client.readLog(path: path)
            if latestLog != logText { logText = latestLog }
        }
    }

    var appVersion: String {
        buildVersion.value ?? "dev"
    }

    var buildVersion: AppBuildVersion {
        AppBuildVersion(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
    }

    @Published var updateStatus: String?
    @Published var updateAvailable = false
    @Published var isCheckingUpdate = false
    @Published var isUpdatingApp = false
    @Published var isInstallingAppUpdate = false
    @Published var updateProgress: Double?
    @Published var coreUpdatePending = UserDefaults.standard.bool(forKey: "coreUpdatePending")
    private var availableRelease: AppUpdateRelease?
    private var appUpdateTask: Task<Void, Never>?
    private var updateOperationID: UUID?

    var appUpdateHelp: String {
        AppUpdater.installationProblem ?? "直接下载、校验并安装更新，完成后自动重新打开 App。"
    }
    var canInstallAppUpdate: Bool { AppUpdater.installationProblem == nil }

    func checkForUpdates() {
        guard !isCheckingUpdate, !isUpdatingApp else { return }
        isCheckingUpdate = true
        updateStatus = "正在检查…"
        updateAvailable = false
        availableRelease = nil
        Task {
            defer { isCheckingUpdate = false }
            do {
                let latest = try await AppUpdater().latestRelease()
                if latest.isNewer(than: buildVersion.value) {
                    availableRelease = latest
                    updateAvailable = true
                    updateStatus = "发现新版本 \(latest.tag_name)，\(buildVersion.detail)"
                    // Missing assets should be visible before the user starts a download.
                    _ = try latest.installationAssets()
                } else {
                    updateStatus = "已是最新版本（\(appVersion)）"
                }
            } catch {
                availableRelease = nil
                updateAvailable = false
                updateStatus = "检查失败：\(error.localizedDescription)"
            }
        }
    }

    func installAppUpdate() {
        guard let release = availableRelease, canInstallAppUpdate,
              !isUpdatingApp, !isCheckingUpdate, !isBusy else { return }
        let operationID = UUID()
        updateOperationID = operationID
        isUpdatingApp = true
        isBusy = true
        updateProgress = nil
        appUpdateTask = Task {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lan-proxy-app-update-\(UUID().uuidString)")
            var relaunchScheduled = false
            defer {
                if !relaunchScheduled { try? FileManager.default.removeItem(at: directory) }
                isUpdatingApp = false
                isBusy = false
                isInstallingAppUpdate = false
                updateProgress = nil
                updateOperationID = nil
                appUpdateTask = nil
            }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                let updater = AppUpdater()
                let staged = try await updater.prepare(release, directory: directory, progress: { value in
                    Task { @MainActor in
                        guard self.updateOperationID == operationID, !self.isInstallingAppUpdate else { return }
                        self.updateProgress = value
                    }
                }, phase: { text in
                    Task { @MainActor in
                        guard self.updateOperationID == operationID, !self.isInstallingAppUpdate else { return }
                        self.updateStatus = text
                    }
                })
                try Task.checkCancellation()
                isInstallingAppUpdate = true
                updateStatus = "正在安装，完成后将重新打开 App…"
                let destination = Bundle.main.bundleURL.resolvingSymlinksInPath()
                try AppUpdater.launchRelaunchHelper(directory: directory, destination: destination)
                try await updater.install(staged, at: destination)
                // The existing daemon can continue until the user chooses to switch cores.
                UserDefaults.standard.set(true, forKey: "coreUpdatePending")
                try Data().write(to: directory.appendingPathComponent("relaunch"), options: .atomic)
                relaunchScheduled = true
                NSApplication.shared.terminate(nil)
            } catch {
                if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                    updateStatus = "已取消更新，可以重新下载。"
                } else {
                    updateStatus = "更新失败：\(error.localizedDescription)"
                }
            }
        }
    }

    func cancelAppUpdate() {
        guard !isInstallingAppUpdate else { return }
        appUpdateTask?.cancel()
    }

    func applyUpdatedCore() {
        Task {
            let wasRunning = isRunning
            let ok = await performAsync(wasRunning ? "新版核心已启用" : "新版核心已安装") {
                try await self.client.updateBundledCore(restart: wasRunning)
            }
            if ok {
                coreUpdatePending = false
                cliNeedsCoreRestart = false
                UserDefaults.standard.removeObject(forKey: "coreUpdatePending")
            }
        }
    }

    func revealLog() {
        guard let path = status?.logFile else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    private func perform(_ success: String, operation: @escaping () async throws -> String) {
        guard !isBusy else { return }
        isBusy = true
        notice = nil
        errorMessage = nil
        Task {
            do {
                _ = try await operation()
                showNotice(success)
                await refresh(silent: true)
                updateServiceStatus()
            } catch {
                errorMessage = error.localizedDescription
            }
            isBusy = false
        }
    }

    private func loadProxyConfigIfNeeded(from status: GatewayStatus) {
        guard !didLoadProxyConfig else { return }
        didLoadProxyConfig = true
        guard let proxy = status.proxy else { return }
        let parts = proxy.split(separator: " ", maxSplits: 1).map(String.init)
        guard parts.count == 2, let separator = parts[1].lastIndex(of: ":"),
              let port = Int(parts[1][parts[1].index(after: separator)...]) else { return }
        proxyType = parts[0]
        proxyHost = String(parts[1][..<separator])
        proxyPort = port
    }

    func showNotice(_ text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }
}

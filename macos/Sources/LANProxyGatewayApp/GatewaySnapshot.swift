import Foundation

protocol GatewayReading {
    func status() async throws -> GatewayStatus
    func stats(apiPort: Int, configFile: String) async throws -> RuntimeStats
}

enum GatewayReadIssue: Equatable {
    case status, telemetry, incompatible(Int)

    var message: String {
        switch self {
        case .status: return "无法读取网关状态，请检查核心程序和配置文件。"
        case .telemetry: return "核心正在运行，暂时无法读取实时数据。"
        case .incompatible(let version): return "核心返回的数据版本为 v\(version)，当前应用支持 v3，部分信息可能缺失。"
        }
    }
}

enum ProxyFailurePolicy: String {
    case direct, reject, keepProxy = "keep-proxy", unknown

    var label: String {
        switch self {
        case .direct: return "自动切直连"
        case .reject: return "拒绝连接"
        case .keepProxy: return "保持代理"
        case .unknown: return "策略未知"
        }
    }
}

struct GatewaySnapshot {
    let status: GatewayStatus?
    let stats: RuntimeStats?
    let issue: GatewayReadIssue?
    static let loading = GatewaySnapshot(status: nil, stats: nil, issue: nil)

    static func read(from client: GatewayReading) async -> GatewaySnapshot {
        let status: GatewayStatus
        do { status = try await client.status() }
        catch { return .init(status: nil, stats: nil, issue: .status) }
        guard status.running else { return .init(status: status, stats: nil, issue: nil) }
        do {
            let stats = try await client.stats(apiPort: status.ports.api, configFile: status.configFile)
            let issue = stats.schemaVersion.flatMap { $0 == 3 ? nil : GatewayReadIssue.incompatible($0) }
            return .init(status: status, stats: stats, issue: issue)
        } catch {
            return .init(status: status, stats: nil, issue: .telemetry)
        }
    }

    var policy: ProxyFailurePolicy {
        let action = (stats?.proxyFailAction ?? status?.proxyFailAction ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return action.isEmpty ? .direct : ProxyFailurePolicy(rawValue: action) ?? .unknown
    }

    var stoppedComponents: [ComponentHealth] { stats?.components?.filter { !$0.running } ?? [] }
    var proxyDown: Bool { stats?.egressHealth?.proxyDown == true }
    var summary: String {
        guard let status else { return issue == nil ? "正在读取网关" : "网关状态未知" }
        guard status.running else { return status.configured ? "网关已停止" : "等待初始化" }
        if stats == nil { return "实时数据不可用" }
        if proxyDown { return "代理异常 · \(policy.label)" }
        if !stoppedComponents.isEmpty { return "组件已停止" }
        return "网关运行中"
    }
}

extension RuntimeStats {
    func recentProbe(for exit: String, at now: Date = Date()) -> ProbePoint? {
        health(for: exit)?.history.last { (0..<30).contains(now.timeIntervalSince($0.at)) }
    }
}

// Overlapping explicit requests share a follow-up read. A write completing
// during an earlier read must never be acknowledged by that earlier read.
@MainActor
final class GatewayRefreshQueue {
    private var busy = false
    private var pending: [CheckedContinuation<Void, Never>] = []

    func run(periodic: Bool = false, read: () async -> Void) async {
        if busy {
            if !periodic { await withCheckedContinuation { pending.append($0) } }
            return
        }
        busy = true
        defer { busy = false }
        await read()
        while !pending.isEmpty {
            let waiting = pending
            pending.removeAll()
            await read()
            for request in waiting { request.resume() }
        }
    }
}

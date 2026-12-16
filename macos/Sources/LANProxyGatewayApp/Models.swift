import Foundation

// Go emits RFC 3339 with optional fractional seconds. Older macOS versions
// require the format style to match the presence of the fractional part.
func gatewayTelemetryDecoder() -> JSONDecoder {
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .custom { decoder in
        let value = try decoder.singleValueContainer().decode(String.self)
        let format = Date.ISO8601FormatStyle(timeZoneSeparator: .colon,
                                             includingFractionalSeconds: value.contains("."))
        return try format.parse(value)
    }
    return decoder
}

struct GatewayStatus: Decodable {
    let accessMode: String?
    let httpProxy: LANHTTPProxyStatus?
    let localSystemProxy: LocalSystemProxyStatus?
    let configured: Bool
    let running: Bool
    let egress: String
    let proxy: String?
    let upstreams: [NamedUpstreamStatus]?
    let upstreamGroups: [UpstreamGroupStatus]?
    let routing: [RoutingRule]?
    let dns: DNSStatus
    let quicBlock: Bool
    let ipv6Policy: String?
    let proxyFailAction: String?
    let gateway: NetworkStatus
    let ports: PortsStatus
    let configFile: String
    let logFile: String

    enum CodingKeys: String, CodingKey {
        case accessMode = "access_mode"
        case httpProxy = "http_proxy"
        case localSystemProxy = "local_system_proxy"
        case configured, running, egress, proxy, upstreams, routing, dns, gateway, ports
        case upstreamGroups = "upstream_groups"
        case quicBlock = "quic_block"
        case ipv6Policy = "ipv6_policy"
        case proxyFailAction = "proxy_fail_action"
        case configFile = "config_file"
        case logFile = "log_file"
    }
}

struct NamedUpstreamStatus: Codable, Identifiable, Equatable {
    let name: String
    let type: String
    let host: String
    let port: Int
    let username: String?
    let passwordSet: Bool
    let tls: Bool
    let skipCertVerify: Bool
    let via: String

    var id: String { name }
    var isChained: Bool { via == "proxy" }
    var protocolLabel: String {
        if type == "http" && tls { return "HTTPS (TLS)" }
        if type == "socks5" && tls { return "SOCKS5 (TLS)" }
        return type.uppercased()
    }
    var actionValue: String { "proxy:\(name)" }

    enum CodingKeys: String, CodingKey {
        case name, type, host, port, username, tls, via
        case passwordSet = "password_set"
        case skipCertVerify = "skip_cert_verify"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        type = try c.decode(String.self, forKey: .type)
        host = try c.decode(String.self, forKey: .host)
        port = try c.decode(Int.self, forKey: .port)
        username = try c.decodeIfPresent(String.self, forKey: .username)
        passwordSet = try c.decodeIfPresent(Bool.self, forKey: .passwordSet) ?? false
        tls = try c.decodeIfPresent(Bool.self, forKey: .tls) ?? false
        skipCertVerify = try c.decodeIfPresent(Bool.self, forKey: .skipCertVerify) ?? false
        via = try c.decodeIfPresent(String.self, forKey: .via) ?? "direct"
    }

    init(name: String, type: String, host: String, port: Int, username: String? = nil, passwordSet: Bool = false, tls: Bool = false, skipCertVerify: Bool = false, via: String = "direct") {
        self.name = name
        self.type = type
        self.host = host
        self.port = port
        self.username = username
        self.passwordSet = passwordSet
        self.tls = tls
        self.skipCertVerify = skipCertVerify
        self.via = via
    }

    func toInput(password: String = "", keepPassword: Bool = true) -> NamedUpstreamInput {
        NamedUpstreamInput(
            name: name,
            type: type,
            host: host,
            port: port,
            username: username ?? "",
            password: password,
            keepPassword: keepPassword && password.isEmpty && passwordSet,
            tls: tls,
            skipCertVerify: skipCertVerify,
            via: via
        )
    }
}

struct NamedUpstreamInput: Codable, Equatable {
    var name: String
    var type: String
    var host: String
    var port: Int
    var username: String
    var password: String
    var keepPassword: Bool
    var tls: Bool
    var skipCertVerify: Bool
    var via: String

    enum CodingKeys: String, CodingKey {
        case name, type, host, port, username, password, tls, via
        case keepPassword = "keep_password"
        case skipCertVerify = "skip_cert_verify"
    }
}

struct UpstreamGroupStatus: Codable, Identifiable, Equatable {
    let name: String
    let enabled: Bool
    let active: String?
    let members: [String]

    var id: String { name }
    var actionValue: String { "proxy:\(name)" }

    enum CodingKeys: String, CodingKey {
        case name, enabled, active, members
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        active = try c.decodeIfPresent(String.self, forKey: .active)
        members = try c.decodeIfPresent([String].self, forKey: .members) ?? []
    }

    init(name: String, enabled: Bool = true, active: String? = nil, members: [String]) {
        self.name = name
        self.enabled = enabled
        self.active = active
        self.members = members
    }

    func toInput() -> UpstreamGroupInput {
        UpstreamGroupInput(
            name: name,
            enabled: enabled,
            active: active ?? members.first ?? "",
            members: members
        )
    }
}

struct UpstreamGroupInput: Codable, Equatable {
    var name: String
    var enabled: Bool
    var active: String
    var members: [String]
}

struct RuleMigrationResult: Decodable, Equatable {
    let mode: String
    let from: String
    let to: String
    let affected: Int
    let skipped: Int?
}

struct UpstreamTestResult: Decodable {
    let ok: Bool
    let name: String
    let via: String
    let viaEndpoint: String?
    let viaOK: Bool?
    let viaLatencyMS: Int64?
    let latencyMS: Int64?
    let egressIdentity: EgressIdentity?
    let error: String?

    enum CodingKeys: String, CodingKey {
        case ok, name, via, error
        case viaEndpoint = "via_endpoint"
        case viaOK = "via_ok"
        case viaLatencyMS = "via_latency_ms"
        case latencyMS = "latency_ms"
        case egressIdentity = "egress_identity"
    }
}

struct RoutingRule: Codable, Identifiable, Equatable {
    var id = UUID()
    var type: String
    var value: String
    var action: String
    var group: String
    var learned: Bool

    init(id: UUID = UUID(), type: String, value: String, action: String, group: String = "", learned: Bool = false) {
        self.id = id
        self.type = type
        self.value = value
        self.action = action
        self.group = group
        self.learned = learned
    }

    enum CodingKeys: String, CodingKey { case type, value, action, group, learned }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = UUID()
        type = try values.decode(String.self, forKey: .type)
        value = try values.decode(String.self, forKey: .value)
        action = try values.decode(String.self, forKey: .action)
        group = try values.decodeIfPresent(String.self, forKey: .group) ?? ""
        learned = try values.decodeIfPresent(Bool.self, forKey: .learned) ?? false
    }
}

struct DNSStatus: Decodable {
    let enabled: Bool
    let port: Int
    let hijack: Bool
    let fakeIP: Bool

    enum CodingKeys: String, CodingKey {
        case enabled, port, hijack
        case fakeIP = "fake_ip"
    }
}

struct NetworkStatus: Decodable {
    let ipForward: Bool
    let interface: String
    let localIP: String
    let router: String

    enum CodingKeys: String, CodingKey {
        case ipForward = "IPForward"
        case interface = "Interface"
        case localIP = "LocalIP"
        case router = "Router"
    }
}

struct PortsStatus: Decodable {
    let redir: Int
    let udpRedir: Int?
    let api: Int
    let dns: Int

    enum CodingKeys: String, CodingKey {
        case redir, api, dns
        case udpRedir = "udp_redir"
    }
}

struct UDPRelayStats: Decodable {
    let sessions: Int
    let listen: String
}

struct ComponentHealth: Decodable, Identifiable {
    let name: String
    let running: Bool
    let crashes: Int

    var id: String { name }
}

struct HostTUNStatus: Decodable {
    let detected: Bool
    let interface: String?
    let conflictingRange: String?
    let effectiveFakeIPRange: String?
    let autoShifted: Bool

    enum CodingKeys: String, CodingKey {
        case detected, interface
        case conflictingRange = "conflicting_range"
        case effectiveFakeIPRange = "effective_fake_ip_range"
        case autoShifted = "auto_shifted"
    }
}

struct RuntimeStats: Decodable {
    let proxyFailAction: String?
    let hotspot: HotspotStatus?
    let usageHistory: [DailyUsage]?
    let httpProxy: LANHTTPProxyStatus?
    let localSystemProxy: LocalSystemProxyStatus?
    let schemaVersion: Int?
    let egress: String
    let proxy: String?
    let uptimeSec: Int64
    let relay: RelayStats
    let udpRelay: UDPRelayStats?
    let dns: DNSStats?
    let health: HealthStats
    let exitHealth: [String: HealthStats]?
    let fallback: FallbackStats?
    let egressHealth: EgressHealthStats?
	let deviceAdaptive: DeviceAdaptiveStats?
    let components: [ComponentHealth]?
    let hostTUN: HostTUNStatus?

    enum CodingKeys: String, CodingKey {
        case proxyFailAction = "proxy_fail_action"
        case hotspot
        case usageHistory = "usage_history"
        case httpProxy = "http_proxy"
        case localSystemProxy = "local_system_proxy"
        case egress, proxy, relay, dns, health, fallback, components
        case schemaVersion = "schema_version"
        case uptimeSec = "uptime_sec"
        case exitHealth = "exit_health"
        case udpRelay = "udp_relay"
		case egressHealth = "egress_health"
		case deviceAdaptive = "device_adaptive"
        case hostTUN = "host_tun"
    }
}

extension RuntimeStats {
    func health(for exit: String) -> HealthStats? {
        if let exitHealth { return exitHealth[exit] }
        return egress == exit ? health : nil
    }
}

struct DeviceAdaptiveStats: Decodable {
	let threshold: Int
	let windowSeconds: Int
	let directSeconds: Int
	let devices: [DeviceAdaptiveState]

	enum CodingKeys: String, CodingKey {
		case threshold, devices
		case windowSeconds = "window_seconds"
		case directSeconds = "direct_seconds"
	}

	init(from decoder: Decoder) throws {
		let v = try decoder.container(keyedBy: CodingKeys.self)
		threshold = try v.decodeIfPresent(Int.self, forKey: .threshold) ?? 5
		windowSeconds = try v.decodeIfPresent(Int.self, forKey: .windowSeconds) ?? 120
		directSeconds = try v.decodeIfPresent(Int.self, forKey: .directSeconds) ?? 900
		devices = try v.decodeIfPresent([DeviceAdaptiveState].self, forKey: .devices) ?? []
	}
}

struct DeviceAdaptiveState: Decodable, Identifiable {
	let device: String
	let mode: String
	let failureCount: Int
	let hosts: [String]
	let since: Date?
	let until: Date?
	var id: String { device }

	enum CodingKeys: String, CodingKey {
		case device, mode, hosts, since, until
		case failureCount = "failure_count"
	}

	init(from decoder: Decoder) throws {
		let v = try decoder.container(keyedBy: CodingKeys.self)
		device = try v.decode(String.self, forKey: .device)
		mode = try v.decodeIfPresent(String.self, forKey: .mode) ?? "observing"
		failureCount = try v.decodeIfPresent(Int.self, forKey: .failureCount) ?? 0
		hosts = try v.decodeIfPresent([String].self, forKey: .hosts) ?? []
		since = try v.decodeIfPresent(Date.self, forKey: .since)
		until = try v.decodeIfPresent(Date.self, forKey: .until)
	}
}

struct EgressHealthStats: Decodable {
    let proxyDown: Bool
    let since: Date?
    let actions: [EgressAction]
    let alerts: [String]
    let directFailures: [DirectFailure]
    let failureStats: [EgressFailureStat]
    let alertThreshold: Int
    let alertWindowSec: Int
    let statsWindowSec: Int

    enum CodingKeys: String, CodingKey {
        case actions, alerts
        case proxyDown = "proxy_down"
        case since
        case directFailures = "direct_failures"
        case failureStats = "failure_stats"
        case alertThreshold = "alert_threshold"
        case alertWindowSec = "alert_window_sec"
        case statsWindowSec = "stats_window_sec"
    }

    init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        proxyDown = try v.decodeIfPresent(Bool.self, forKey: .proxyDown) ?? false
        since = try v.decodeIfPresent(Date.self, forKey: .since)
        actions = try v.decodeIfPresent([EgressAction].self, forKey: .actions) ?? []
        alerts = try v.decodeIfPresent([String].self, forKey: .alerts) ?? []
        directFailures = try v.decodeIfPresent([DirectFailure].self, forKey: .directFailures) ?? []
        failureStats = try v.decodeIfPresent([EgressFailureStat].self, forKey: .failureStats) ?? []
        alertThreshold = try v.decodeIfPresent(Int.self, forKey: .alertThreshold) ?? 3
        alertWindowSec = try v.decodeIfPresent(Int.self, forKey: .alertWindowSec) ?? 600
        statsWindowSec = try v.decodeIfPresent(Int.self, forKey: .statsWindowSec) ?? 3600
    }
}

struct EgressAction: Decodable, Identifiable {
    let at: Date
    let text: String
    var id: String { "\(at.timeIntervalSince1970)-\(text)" }
}

struct DirectFailure: Decodable, Identifiable {
    let device: String
    let host: String
    let reason: String
    let count: Int
    let lastAt: Date?
    var id: String { "\(device)-\(host)" }

    enum CodingKeys: String, CodingKey {
        case device, host, reason, count
        case lastAt = "last_at"
    }

    init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        device = try v.decodeIfPresent(String.self, forKey: .device) ?? ""
        host = try v.decodeIfPresent(String.self, forKey: .host) ?? ""
        reason = try v.decodeIfPresent(String.self, forKey: .reason) ?? ""
        count = try v.decodeIfPresent(Int.self, forKey: .count) ?? 1
        lastAt = try v.decodeIfPresent(Date.self, forKey: .lastAt)
    }
}

struct EgressFailureStat: Decodable, Identifiable {
    let device: String
    let host: String
    let reason: String
    let count: Int
    let lastAt: Date?
    let suppressed: Bool
    let alerting: Bool
    var id: String { "\(device)-\(host)" }

    enum CodingKeys: String, CodingKey {
        case device, host, reason, count, suppressed, alerting
        case lastAt = "last_at"
    }

    init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        device = try v.decodeIfPresent(String.self, forKey: .device) ?? ""
        host = try v.decodeIfPresent(String.self, forKey: .host) ?? ""
        reason = try v.decodeIfPresent(String.self, forKey: .reason) ?? ""
        count = try v.decodeIfPresent(Int.self, forKey: .count) ?? 0
        lastAt = try v.decodeIfPresent(Date.self, forKey: .lastAt)
        suppressed = try v.decodeIfPresent(Bool.self, forKey: .suppressed) ?? false
        alerting = try v.decodeIfPresent(Bool.self, forKey: .alerting) ?? false
    }
}

struct LearningSettings: Codable {
    var enabled: Bool
    var confirmations: Int
    var autoSave: Bool
    var directWaitSeconds = 5
    var proxyWaitSeconds = 5
    var maxDirectWaitSeconds = 30
    var cooldownSeconds = 30
    var memoryMinutes = 10
    var responsePolicySupported = false
    enum CodingKeys: String, CodingKey {
        case enabled, confirmations
        case autoSave = "auto_save"
        case directWaitSeconds = "direct_wait_seconds", proxyWaitSeconds = "proxy_wait_seconds"
        case maxDirectWaitSeconds = "max_direct_wait_seconds", cooldownSeconds = "cooldown_seconds", memoryMinutes = "memory_minutes"
    }
    init(enabled: Bool, confirmations: Int, autoSave: Bool) {
        self.enabled = enabled; self.confirmations = confirmations; self.autoSave = autoSave
    }
    init(from decoder: Decoder) throws {
        let v = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try v.decode(Bool.self, forKey: .enabled)
        confirmations = try v.decode(Int.self, forKey: .confirmations)
        autoSave = try v.decode(Bool.self, forKey: .autoSave)
        directWaitSeconds = try v.decodeIfPresent(Int.self, forKey: .directWaitSeconds) ?? 5
        proxyWaitSeconds = try v.decodeIfPresent(Int.self, forKey: .proxyWaitSeconds) ?? 5
        maxDirectWaitSeconds = try v.decodeIfPresent(Int.self, forKey: .maxDirectWaitSeconds) ?? 30
        cooldownSeconds = try v.decodeIfPresent(Int.self, forKey: .cooldownSeconds) ?? 30
        memoryMinutes = try v.decodeIfPresent(Int.self, forKey: .memoryMinutes) ?? 10
        responsePolicySupported = v.contains(.directWaitSeconds)
    }
}

struct FallbackStats: Decodable {
    let settings: LearningSettings?
    let strategy: String
    let ignored: [String]
    let threshold: Int
    let windowHours: Int
    let candidates: [FallbackCandidate]
    let learned: [RoutingRule]

    enum CodingKeys: String, CodingKey {
        case settings, strategy, threshold, candidates, learned, ignored
        case windowHours = "window_hours"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        settings = try values.decodeIfPresent(LearningSettings.self, forKey: .settings)
        strategy = try values.decodeIfPresent(String.self, forKey: .strategy) ?? "legacy"
        ignored = try values.decodeIfPresent([String].self, forKey: .ignored) ?? []
        threshold = try values.decodeIfPresent(Int.self, forKey: .threshold) ?? 3
        windowHours = try values.decodeIfPresent(Int.self, forKey: .windowHours) ?? 24
        candidates = try values.decodeIfPresent([FallbackCandidate].self, forKey: .candidates) ?? []
        learned = try values.decodeIfPresent([RoutingRule].self, forKey: .learned) ?? []
    }
}

struct FallbackCandidate: Decodable, Identifiable {
    let host: String
    let count: Int
    let lastAt: Date
    var id: String { host }

    enum CodingKeys: String, CodingKey {
        case host, count
        case lastAt = "last_at"
    }
}

struct LANHTTPProxyStatus: Decodable, Equatable {
    let enabled: Bool
    let port: Int
    let auth: String
    let username: String
    let passwordSet: Bool
    let authBypassIPs: [String]?
    enum CodingKeys: String, CodingKey {
        case enabled, port, auth, username
        case passwordSet = "password_set"
        case authBypassIPs = "auth_bypass_ips"
    }
}

struct LocalSystemProxyStatus: Decodable, Equatable {
    let supported: Bool
    let enabled: Bool
    let desired: Bool?
    let guardEnabled: Bool?
    let port: Int?
    let current: String?
    let conflict: Bool?
    let reappliedCount: Int?
    let lastOverwrittenBy: String?
    let repeatedConflict: Bool?

    enum CodingKeys: String, CodingKey {
        case supported, enabled, desired, port, current, conflict
        case guardEnabled = "guard"
        case reappliedCount = "reapplied_count"
        case lastOverwrittenBy = "last_overwritten_by"
        case repeatedConflict = "repeated_conflict"
    }
}

struct DailyUsage: Decodable {
    let egress: String?
    let proxyEndpoint: String?
    let destination: String?
    let service: String?
    var total: Int64 { up + down }
    let date: String
    let device: String
    let ingress: String
    let up: Int64
    let down: Int64
    let connections: Int64
    let lastSeen: Date
    enum CodingKeys: String, CodingKey {
        case date, device, ingress, up, down, connections, egress, destination, service
        case proxyEndpoint = "proxy_endpoint"
        case lastSeen = "last_seen"
    }
}

struct HotspotStatus: Decodable {
    let stage: String?

    let supported: Bool
    let available: Bool
    let enabled: Bool
    let applied: Bool
    let message: String
    let interface: String
    let ip: String
    let cidr: String
    let uplink: String

    func containsClient(_ address: String) -> Bool {
        func ipv4(_ value: String) -> UInt32? {
            let parts = value.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 4 else { return nil }
            var result: UInt32 = 0
            for part in parts {
                guard let byte = UInt8(part) else { return nil }
                result = (result << 8) | UInt32(byte)
            }
            return result
        }
        let parts = cidr.split(separator: "/", omittingEmptySubsequences: false)
        guard address != ip, parts.count == 2, let bits = Int(parts[1]), (0...32).contains(bits),
              let network = ipv4(String(parts[0])), let client = ipv4(address) else { return false }
        let mask: UInt32 = bits == 0 ? 0 : UInt32.max << (32 - bits)
        return client & mask == network & mask
    }
}

// Runtime confirmation is distinct from saved settings and Wi-Fi availability.
enum HotspotControlState: Equatable {
    case off, enabling, stopping, verifying, enabled, waiting, needsCoreUpdate, unavailable, failed

    static func resolve(operation: String?, error: String?, desired: Bool,
                        running: Bool, hasStats: Bool, runtime: HotspotStatus?) -> Self {
        if operation == "enable" || operation == "use-lan" { return .enabling }
        if operation == "disable" { return .stopping }
        if operation == "verify" { return .verifying }
        if error != nil { return .failed }
        if running, let runtime, runtime.enabled {
            if runtime.applied { return .enabled }
            return runtime.stage == "apply_failed" ? .failed : .waiting
        }
        if desired {
            if !running || !hasStats { return .unavailable }
            if runtime == nil { return .needsCoreUpdate }
            return .waiting
        }
        return .off
    }

    var title: String {
        switch self {
        case .off: return "热点接管未开启"
        case .enabling: return "正在开启热点接管…"
        case .stopping: return "正在停止热点接管…"
        case .verifying: return "正在确认接管结果…"
        case .enabled: return "热点接管已开启"
        case .waiting: return "接管尚未生效 · 等待热点就绪"
        case .needsCoreUpdate: return "接管尚未生效 · 需要更新后台核心"
        case .unavailable: return "暂时无法确认接管状态"
        case .failed: return "热点接管操作失败"
        }
    }

    var isWorking: Bool { self == .enabling || self == .stopping || self == .verifying }
}

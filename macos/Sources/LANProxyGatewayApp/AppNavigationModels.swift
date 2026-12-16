import Foundation

struct AppBuildVersion {
    let value: String?

    init(_ bundleVersion: String?) {
        let trimmed = bundleVersion?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let normalized = trimmed.hasPrefix("v") ? String(trimmed.dropFirst()) : trimmed
        value = ["", "0.0.0", "dev"].contains(normalized) ? nil : normalized
    }

    var detail: String {
        guard let value else { return "开发预览 · 未标记版本" }
        return value.contains("-") ? "开发预览 v\(value)" : "当前版本 v\(value)"
    }
}

enum AppSection: String, CaseIterable, Identifiable {
    case overview = "网络总览"
    case rules = "配置规则"
    case devices = "设备接入"
    case connections = "流量记录"
    case settings = "设置"

    var id: String { rawValue }

    var navigationIcon: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .rules: return "arrow.triangle.branch"
        case .devices: return "desktopcomputer"
        case .connections: return "waveform.path.ecg"
        case .settings: return "gearshape"
        }
    }

    var systemImage: String {
        switch self {
        case .overview: return "point.3.connected.trianglepath.dotted"
        case .rules: return "network"
        case .devices: return "gamecontroller"
        case .connections: return "activity"
        case .settings: return "settings"
        }
    }
}

struct AppSectionCache {
    private(set) var visited: Set<AppSection> = []

    mutating func visit(_ section: AppSection?) {
        visited.insert(section ?? .overview)
    }

    func sections(including section: AppSection?) -> [AppSection] {
        let current = section ?? .overview
        return AppSection.allCases.filter { visited.contains($0) || $0 == current }
    }
}

struct ContentSheetSizing {
    let width: Double
    let maximumHeight: Double

    static let information = ContentSheetSizing(width: 480, maximumHeight: 420)
    static let policy = ContentSheetSizing(width: 420, maximumHeight: 560)
    static let access = ContentSheetSizing(width: 600, maximumHeight: 680)
    static let services = ContentSheetSizing(width: 680, maximumHeight: 620)
    static let records = ContentSheetSizing(width: 620, maximumHeight: 620)
    static let workspace = ContentSheetSizing(width: 900, maximumHeight: 720)
    static let settings = ContentSheetSizing(width: 740, maximumHeight: 680)
    static let probe = ContentSheetSizing(width: 360, maximumHeight: 300)

    func fittedSize(contentHeight: Double, headerHeight: Double, availableWidth: Double, availableHeight: Double) -> CGSize {
        let fittedWidth = max(1, min(width, availableWidth))
        let heightLimit = max(1, min(maximumHeight, availableHeight))
        let fittedHeight = min(heightLimit, max(120, contentHeight + headerHeight + 1))
        return CGSize(width: fittedWidth, height: fittedHeight)
    }
}

// MARK: - NAT Diagnosis

struct NATDiagResult: Decodable {
    let natType: String
    let externalIP: String
    let externalPort: Int
    let doubleNAT: Bool
    let doubleNATDetail: String?
    let upnp: UPnPStatusResult
    let warnings: [String]?

    enum CodingKeys: String, CodingKey {
        case natType = "nat_type"
        case externalIP = "external_ip"
        case externalPort = "external_port"
        case doubleNAT = "double_nat"
        case doubleNATDetail = "double_nat_detail"
        case upnp, warnings
    }
}

struct UPnPStatusResult: Decodable {
    let available: Bool
    let deviceName: String?
    let serviceType: String?

    enum CodingKeys: String, CodingKey {
        case available
        case deviceName = "device_name"
        case serviceType = "service_type"
    }
}

/// Only navigation targets belong here. Searching and opening a destination
/// must never run a gateway command that changes configuration.
struct ConsoleDestination: Identifiable {
    let section: AppSection
    let tab: String
    let title: String
    let icon: String
    let keywords: String
    var id: String { "\(section.id)/\(tab)" }

    init(_ section: AppSection, _ tab: String, _ title: String, _ icon: String, _ keywords: String) {
        self.section = section
        self.tab = tab
        self.title = title
        self.icon = icon
        self.keywords = keywords
    }

    static let all: [Self] = [
        .init(.overview, "", "网络总览", "chart.xyaxis.line", "流量 路径 拓扑 吞吐 出口 健康"),
        .init(.rules, "rules", "分流规则", "list.bullet.rectangle", "域名 IP 优先级 编辑 文本"),
        .init(.rules, "upstreams", "链式出口", "arrow.triangle.branch", "节点 分组 代理 YAML Clash SOCKS5"),
        .init(.rules, "learning", "自动学习", "sparkles", "自学习 待确认 恢复 撤销"),
        .init(.devices, "devices", "我的设备", "desktopcomputer", "在线 设备策略 统计"),
        .init(.devices, "gateway", "静态网关", "network", "透明 旁路由 PS5 Switch Apple TV DNS"),
        .init(.devices, "pac", "PAC 自动代理", "qrcode", "PAC 二维码 手机"),
        .init(.devices, "http", "HTTP 手动代理", "globe", "HTTP HTTPS 端口"),
        .init(.devices, "wifi", "Wi-Fi 热点", "wifi", "共享 WiFi 无线"),
        .init(.connections, "", "流量记录", "waveform.path.ecg", "实时连接 日志 失败 拒绝 响应"),
        .init(.settings, "features", "功能与接入", "switch.2", "故障策略 兜底 HTTP PAC 认证 密码"),
        .init(.settings, "diagnostics", "网络诊断", "stethoscope", "报告 故障 NAT UPnP 组件"),
        .init(.settings, "general", "外观与通用", "paintpalette", "主题 颜色 开机 自启"),
        .init(.settings, "updates", "版本与更新", "arrow.down.circle", "升级 核心"),
        .init(.settings, "agent", "CLI 与 Agent", "terminal", "命令行 Skill AI"),
        .init(.settings, "logs", "实时日志", "text.alignleft", "错误 警告 日志")
    ]

    static func matching(_ query: String) -> [Self] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        return all.filter { entry in
            let text = "\(entry.section.rawValue) \(entry.title) \(entry.keywords)"
            return terms.allSatisfy { text.localizedCaseInsensitiveContains(String($0)) }
        }
    }
}

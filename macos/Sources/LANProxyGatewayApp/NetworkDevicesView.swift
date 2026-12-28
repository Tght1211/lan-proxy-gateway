import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

struct NetworkDevicesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selection = DeviceSelection()
    @State private var inspected: ConnectionInfo?
    @State private var query = ""
    @State private var activeOnly = false
    @State private var sheet: NetworkSheet?
    @AppStorage("hotspotMemoSSID") private var memoSSID = "LAN-Gateway"

    private var guide: String { model.status?.accessMode == "hotspot" ? "wifi" : "gateway" }

    var body: some View {
        HStack(spacing: 0) {
            WorkspaceRail(section: .devices, selection: $model.deviceTab)
            if model.deviceTab == "devices" {
                deviceList.padding(22)
            } else {
                ScrollPage {
                    switch model.deviceTab {
                    case "wifi": Panel(accent: Theme.blue) { hotspotCard }
                    case "": ProgressView("读取设备…")
                    default: Panel(accent: Theme.cyan) { NetworkAccessInstructions(method: model.deviceTab) }
                    }
                    if !model.deviceTab.isEmpty {
                        HStack(spacing: 12) {
                            Image(systemName: "checkmark.circle").foregroundStyle(Theme.cyan)
                            Text("配置完成后，在设备上访问网页，再到「我的设备」确认接入。")
                                .foregroundStyle(Theme.muted).font(.callout)
                            Spacer()
                            Button("查看设备") { model.deviceTab = "devices" }
                        }.padding(.horizontal, 6)
                    }
                }.id(model.deviceTab)
            }
        }
        .sheet(item: $sheet) { NetworkSheetContent(destination: $0).environmentObject(model) }
        .sheet(item: $inspected) { ConnectionDetailSheet(item: $0) }
        .onReceive(model.$snapshot) { snapshot in
            guard model.deviceTab.isEmpty, let status = snapshot.status else { return }
            model.deviceTab = snapshot.stats?.relay.devices.isEmpty == false
                ? "devices" : (status.accessMode == "hotspot" ? "wifi" : "gateway")
        }
        .task { await model.refreshHotspot() }
    }

    private var deviceList: some View {
        let all = model.visibleDevices
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let devices = all.filter { device in
            (!activeOnly || !model.isDeviceInactive(device)) &&
            (term.isEmpty || device.name.localizedCaseInsensitiveContains(term)
                || model.effectiveDeviceLabel(for: device.name).localizedCaseInsensitiveContains(term))
        }
        let selected = selection.current(in: devices)
        return VStack(alignment: .leading, spacing: 18) {
            WorkspaceTitle(title: "我的设备", detail: "共 \(all.count) 台，最近 10 分钟内活跃 \(model.activeDeviceCount) 台") {
                Toggle("仅看活跃", isOn: $activeOnly).toggleStyle(.checkbox)
                ConsoleSearch(placeholder: "名称或 IP", text: $query).frame(width: 182)
                Button { model.deviceTab = guide } label: {
                    Label("接入设备", systemImage: "plus")
                }.buttonStyle(StudioButtonStyle(primary: true))
            }
            if !devices.isEmpty {
                HStack(alignment: .top, spacing: 16) {
                    ScrollView {
                        LazyVStack(spacing: 7) {
                            ForEach(devices) { device in
                                deviceRow(device, selected: selected?.name == device.name)
                            }
                        }.padding(1)
                    }.frame(width: 242)
                    if let selected {
                        ScrollView {
                            deviceInspector(selected).padding(1)
                        }.id(selected.name)
                        .onAppear { selection.address = selected.name }
                    } else {
                        Text("当前设备已不在列表中，请重新选择。")
                            .foregroundStyle(Theme.muted).frame(maxWidth: .infinity).padding(.top, 64)
                    }
                }
            } else {
                Panel {
                    VStack(spacing: 12) {
                        GatewayArtwork().frame(width: 215, height: 150)
                        Text(all.isEmpty ? "等待第一台设备接入" : "没有符合条件的设备").font(.title2.bold())
                        if all.isEmpty {
                            Text("设备接入后，访问任意网页即可在这里看到流量。").foregroundStyle(Theme.muted)
                            Button("打开接入指南") { model.deviceTab = guide }.buttonStyle(StudioButtonStyle(primary: true))
                        } else {
                            Button("清除筛选") { query = ""; activeOnly = false }
                        }
                    }.frame(maxWidth: .infinity).padding(.vertical, 32)
                }
                Spacer()
            }
        }
        .onChange(of: query) { _ in
            if selection.current(in: devices) == nil { selection.address = devices.first?.name }
        }
        .onChange(of: activeOnly) { _ in
            if selection.current(in: devices) == nil { selection.address = devices.first?.name }
        }
    }

    private var hotspotCard: some View {
        let runtimeHotspot = model.stats?.hotspot ?? model.hotspot
        let uplink = runtimeHotspot?.uplink.nonEmpty ?? "本机上行网卡"
        let iface = runtimeHotspot?.interface.nonEmpty ?? "共享 Wi-Fi"
        let subnet = runtimeHotspot?.cidr.nonEmpty ?? "自动分配"

        return VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 16) {
                GatewayArtwork().frame(width: 132, height: 90)
                VStack(alignment: .leading, spacing: 5) {
                    Text(memoSSID.nonEmpty ?? "Wi-Fi 热点").font(.system(size: 20, weight: .semibold))
                    Text("让手机、电脑与游戏主机直连 Mac 热点共享出口与分流")
                        .font(.system(size: 13)).foregroundStyle(Theme.muted)
                }
                Spacer()
                StudioTag(text: model.hotspotControlState.title)
            }

            HStack(spacing: 24) {
                accessSummary("网络桥接", "\(uplink) → \(iface)")
                accessSummary("热点状态", model.hotspotControlState.title)
                accessSummary("地址分配", subnet)
            }

            Divider()

            HStack {
                Text(model.hotspotControlDetail)
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
                Spacer(minLength: 16)
                Button("设置 Wi-Fi 与连接设备") { sheet = .access("wifi") }
                    .buttonStyle(StudioButtonStyle(primary: true))
            }
        }
    }

    private func deviceRow(_ device: UsageAggregate, selected: Bool) -> some View {
        let inactive = model.isDeviceInactive(device)
        let label = model.effectiveDeviceLabel(for: device.name)
        return Button { selection.address = device.name } label: {
            HStack(spacing: 11) {
                StudioIcon(deviceIcon(label: label)).frame(width: 26, height: 26)
                    .foregroundStyle(selected ? Theme.cyan : Theme.muted)
                VStack(alignment: .leading, spacing: 6) {
                    Text(label.nonEmpty ?? device.name).font(.headline).lineLimit(1)
                    HStack(spacing: 5) {
                        Circle().fill(inactive ? Theme.muted : Theme.lime).frame(width: 6, height: 6)
                        Text(inactive ? "空闲" : "活跃")
                        Text("·  \(shortBytes(device.total))")
                    }.font(.caption).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                if !model.deviceOverride(for: device.name).isEmpty {
                    Image(systemName: "arrow.triangle.branch").foregroundStyle(Theme.blue).help("已设独立策略")
                }
                if selected { Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.cyan) }
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Theme.soft : Theme.panel, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Theme.cyan.opacity(0.55) : Theme.border))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            .help(device.name).contextMenu {
                Button("查看完整明细") { sheet = .device(device.name) }
                Button("复制 IP") { model.copyToClipboard(device.name, label: "IP") }
            }
    }

    private func deviceInspector(_ device: UsageAggregate) -> some View {
        let ip = device.name
        let label = model.effectiveDeviceLabel(for: ip)
        let records = ((model.stats?.relay.active ?? []) + (model.stats?.relay.recent ?? []))
            .filter { $0.srcIP == ip }.sorted { $0.startedAt > $1.startedAt }.prefix(5)
        return VStack(alignment: .leading, spacing: 14) {
            Panel(accent: Theme.cyan) {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 13) {
                        StudioIcon(deviceIcon(label: label)).frame(width: 32, height: 32).foregroundStyle(Theme.cyan)
                            .padding(12).background(Theme.soft, in: RoundedRectangle(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(label.nonEmpty ?? ip).font(.system(size: 19, weight: .bold)).lineLimit(1).help(label.nonEmpty ?? ip)
                                CopyButton(value: ip, label: "IP")
                            }
                            Text(deviceSubtitle(ip)).font(.callout).foregroundStyle(Theme.muted).textSelection(.enabled)
                        }
                        Spacer()
                        Button("完整明细") { sheet = .device(ip) }.buttonStyle(StudioButtonStyle(primary: false))
                    }
                    Divider()
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("设备分流策略").font(.headline)
                            Text("切换后立即生效").font(.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        if model.adaptiveDeviceState(for: ip)?.mode == "direct" {
                            StudioTag(text: "自适应直连", tint: Theme.yellow)
                        }
                        devicePolicyMenu(ip: ip, current: model.deviceOverride(for: ip)).id(ip)
                    }
                    Divider()
                    HStack {
                        deviceStat("累计下载", shortBytes(device.down), Theme.cyan)
                        deviceStat("累计上传", shortBytes(device.up), Theme.upload)
                        deviceStat("累计连接", "\(device.connections)", Theme.text)
                    }
                    GeometryReader { geo in
                        let fraction = Double(device.down) / Double(max(1, device.total))
                        ZStack(alignment: .leading) {
                            Rectangle().fill(device.total > 0 ? Theme.upload : Theme.border)
                            Rectangle().fill(Theme.cyan).frame(width: geo.size.width * fraction)
                        }.clipShape(Capsule())
                    }.frame(height: 6)
                }
            }
            Panel(padding: 17) {
                HStack {
                    Text("近期连接").font(.headline)
                    Spacer()
                    Text("点按查看详情").font(.caption).foregroundStyle(Theme.muted)
                }.padding(.bottom, 10)
                if records.isEmpty { Text("暂无近期连接").foregroundStyle(Theme.muted) }
                ForEach(records) { record in
                    Divider()
                    Button { inspected = record } label: {
                        HStack(spacing: 12) {
                            Text(record.startedAt.formatted(date: .omitted, time: .standard))
                                .foregroundStyle(Theme.muted).monospacedDigit()
                            Text(record.dstHost).lineLimit(1).truncationMode(.middle).help(record.dstHost)
                            Spacer(minLength: 0)
                            Text(record.rejected ? "拒绝" : record.viaProxy ? "代理" : "直连")
                                .foregroundStyle(record.rejected ? Theme.coral : record.viaProxy ? Theme.cyan : Theme.blue)
                            Text(shortBytes(record.down + record.up)).frame(width: 76, alignment: .trailing)
                        }.font(.callout).frame(height: 33)
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).help("查看连接详情")
                }
            }
        }
    }

    private func deviceStat(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.caption).foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 20, weight: .bold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).foregroundStyle(color)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func devicePolicyMenu(ip: String, current: String) -> some View {
        let info: (title: String, tint: Color) = {
            switch current {
            case "proxy": return ("强制代理", Theme.cyan)
            case "direct": return ("强制直连", Theme.lime)
            case "reject": return ("拒绝访问", Theme.coral)
            case let action where action.hasPrefix("proxy:"): return ("指定出口", Theme.cyan)
            default: return ("默认分流", Theme.muted)
            }
        }()

        return Menu {
            Button { model.setDeviceOverride(ip, action: "") } label: {
                Label("默认分流（按全局规则）", systemImage: current.isEmpty ? "checkmark" : "arrow.triangle.branch")
            }
            Button { model.setDeviceOverride(ip, action: "proxy") } label: {
                Label("强制代理", systemImage: current == "proxy" ? "checkmark" : "bolt.horizontal.circle")
            }
            Button { model.setDeviceOverride(ip, action: "direct") } label: {
                Label("强制直连", systemImage: current == "direct" ? "checkmark" : "arrow.up.right.circle")
            }
            Divider()
            Button(role: .destructive) { model.setDeviceOverride(ip, action: "reject") } label: {
                Label("拒绝访问", systemImage: current == "reject" ? "checkmark" : "nosign")
            }
        } label: {
            HStack(spacing: 5) {
                Circle().fill(info.tint).frame(width: 6, height: 6)
                Text(info.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(current.isEmpty ? Theme.text : info.tint)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9))
                    .foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(current.isEmpty ? Theme.panelRaised : info.tint.opacity(0.12))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusSmall)
                    .stroke(current.isEmpty ? Theme.border : info.tint.opacity(0.35), lineWidth: Theme.borderWidth)
            )
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(model.isBusy)
        .help("切换该设备的专属分流策略（立即生效）")
    }

    private func accessSummary(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(Theme.muted)
            Text(value).font(.system(size: 13.5, weight: .medium, design: .monospaced))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func deviceSubtitle(_ ip: String) -> String {
        let connection = ((model.stats?.relay.active ?? []) + (model.stats?.relay.recent ?? [])).first { $0.srcIP == ip }
        let ingress = connection.map { NetworkIngress.resolve($0, hotspot: model.stats?.hotspot).title } ?? "暂无近期连接"
        return model.effectiveDeviceLabel(for: ip).isEmpty ? ingress : "\(ip) · \(ingress)"
    }
}

struct NetworkAccessInstructions: View {
    @EnvironmentObject private var model: AppModel
    let method: String

    @State private var selectedGuide = "ps5"
    @State private var showProxyAdvanced = false
    @State private var enablingProxy = false

    private var address: String { model.status?.gateway.localIP.nonEmpty ?? "—" }
    private var httpProxy: LANHTTPProxyStatus? { model.status?.httpProxy }
    private var proxyPort: Int { httpProxy?.port ?? 17894 }
    private var pacURL: String { "http://\(address):\(proxyPort)/proxy.pac" }
    private var clashLinks: ClashSubscriptionLinks? {
        if let links = model.clashSubscriptionLinks { return links }
        guard let httpProxy, httpProxy.enabled else { return nil }
        return ClashSubscriptionLinks.build(httpProxy: httpProxy, lanAddress: address, password: model.httpProxyPassword)
    }
    private var clashLocalURL: String { clashLinks?.localURL ?? "http://127.0.0.1:\(proxyPort)/clash.yaml" }
    private var clashLANURL: String? { clashLinks?.lanURL }
    private var isHTTPProxyListening: Bool {
        httpProxy?.enabled == true &&
        model.isRunning &&
        model.stats?.components?.contains(where: { $0.name == "http-proxy" && $0.running }) == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                Image(systemName: method == "gateway" ? "network" : method == "pac" ? "qrcode" : "globe")
                    .font(.system(size: 24)).foregroundStyle(Theme.cyan)
                    .frame(width: 52, height: 52).background(Theme.soft, in: RoundedRectangle(cornerRadius: 14))
                Text(method == "gateway" ? "静态透明网关接入" : method == "pac" ? "自动代理 PAC 接入" : "HTTP 手动代理接入")
                    .font(.system(size: 20, weight: .bold))
                Spacer()
                if method == "gateway" {
                    let lanActive = model.isRunning && model.status?.accessMode != "hotspot"
                    StudioTag(text: lanActive ? "旁路由已就绪" : (model.status?.accessMode == "hotspot" ? "当前为热点模式" : "核心未运行"))
                } else {
                    StudioTag(text: isHTTPProxyListening ? "正在监听 :\(proxyPort)" : (httpProxy?.enabled == true ? "已配置 · 待生效" : "未开启"))
                }
            }

            if method == "gateway" {
                gatewayInstructions
            } else {
                proxyInstructions
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var gatewayInstructions: some View {
        let useGatewayDNS = model.status?.dns.enabled == true
        let occupied = Set((model.stats?.relay.devices ?? []).map(\.name) + [model.status?.gateway.router ?? ""])
        let suggested = suggestedDeviceIPs(gateway: address, occupied: occupied)

        return VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 16), GridItem(.flexible(), spacing: 16)], alignment: .leading, spacing: 14) {
                SetupValue("默认网关 / 路由器", address)
                SetupValue("子网掩码（以当前网络为准，以下为 /24 示例）", "255.255.255.0")
                SetupValue("主 DNS", useGatewayDNS ? address : "保留原路由器 DNS", copyable: useGatewayDNS)
                SetupValue("备用 DNS", useGatewayDNS ? "留空或与主 DNS 相同" : "保留原设置", copyable: false)
            }
            .padding(14)
            .background(Theme.panelRaised)
            .overlay(RoundedRectangle(cornerRadius: Theme.radiusSmall).stroke(Theme.border, lineWidth: Theme.borderWidth))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall))

            if !suggested.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "lightbulb")
                        .font(.caption)
                        .foregroundStyle(Theme.cyan)
                    Text("静态 IP 示例  \(suggested.prefix(2).joined(separator: "、"))。请在路由器确认同网段、未占用且不与 DHCP 冲突。")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
            }

            if model.status?.accessMode == "hotspot" {
                HStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.yellow)
                    Text("当前核心处于 Wi-Fi 热点模式，切换为静态网关模式后局域网设备才能通过本机转发。")
                        .font(.caption).foregroundStyle(Theme.yellow)
                    Spacer()
                    Button("切换为静态网关模式") { Task { await model.configureHotspot("use-lan") } }
                        .buttonStyle(ActionButtonStyle(tint: Theme.cyan))
                        .disabled(model.isBusy)
                }
                .padding(12)
                .background(Theme.yellow.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall))
            }

            Divider()

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("常见终端配置指引").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    HStack(spacing: 6) {
                        guideChip("ps5", "PS5")
                        guideChip("switch", "Switch")
                        guideChip("ios", "iPhone / iPad")
                        guideChip("android", "Android")
                        guideChip("tv", "Apple TV")
                    }
                }
                deviceGuideBody(selectedGuide)
            }
        }
    }

    private func guideChip(_ id: String, _ title: String) -> some View {
        let active = selectedGuide == id
        return Button(title) { selectedGuide = id }
            .buttonStyle(.plain)
            .font(.system(size: 11.5, weight: active ? .semibold : .regular))
            .foregroundStyle(active ? Theme.cyan : Theme.muted)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(active ? Theme.soft : Theme.panelRaised)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(active ? Theme.cyan.opacity(0.45) : Theme.border, lineWidth: Theme.borderWidth))
            .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func deviceGuideBody(_ guide: String) -> some View {
        let parameters = model.status?.dns.enabled == true
            ? "网关和主 DNS 均填 \(address)。"
            : "网关填 \(address)，DNS 保留原设置。"
        let steps: [(String, String)] = {
            switch guide {
            case "ps5":
                return [
                    ("1. 进入网络设置", "设定 → 网络 → 设定 → 设定互联网连接 → 选中当前 Wi-Fi/有线 → 按 Options 键选择「高级设定」。"),
                    ("2. 填写静态参数", "IP 地址选「手动」，按当前网络填写子网掩码。\(parameters)"),
                    ("3. 验证连接", "代理服务器选「不使用」。保存后测试网络，在「流量记录」确认访问路径。")
                ]
            case "switch":
                return [
                    ("1. 修改网络参数", "系统设置 → 互联网 → 互联网设置 → 选中当前网络 → 更改设置。"),
                    ("2. 填写网关与 DNS", "IP 地址设置改为「手动」，\(parameters)"),
                    ("3. 关闭代理", "代理服务器保持「关闭」，保存后点击连接测试验证 NAT 与下载速度。")
                ]
            case "ios":
                return [
                    ("1. 打开 Wi-Fi 详情", "设置 → 无线局域网 → 点击当前 Wi-Fi 右侧的 ⓘ 图标。"),
                    ("2. 推荐方案", "只需代理部分应用时，也可在「PAC 自动代理」查看网址。"),
                    ("3. 使用静态网关", "配置 IP 选「手动」。\(parameters)")
                ]
            case "android":
                return [
                    ("1. 修改 Wi-Fi 静态 IP", "设置 → WLAN → 当前网络详情 → IP 设置改为「静态」。\(parameters)"),
                    ("2. 关闭私有 DNS", "系统设置 → 更多连接 → 私人 DNS 选「关闭」，避免 DoT 绕过本机分流 DNS。"),
                    ("3. 轻量替代", "若仅需浏览器/支持代理的 App 分流，可直接使用「自动代理 PAC」或 HTTP 代理。")
                ]
            default:
                return [
                    ("1. 打开网络设置", "设置 → 网络 → 选中当前 Wi-Fi 或以太网。"),
                    ("2. 手动配置 IP 与 DNS", "配置 IP 改为「手动」，输入同网段空闲 IP。\(parameters)"),
                    ("3. 验证连接", "打开流媒体 App，在「流量记录」确认设备的连接和出口。")
                ]
            }
        }()

        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.offset) { _, item in
                HStack(alignment: .top, spacing: 10) {
                    Text(item.0)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.cyan)
                        .frame(width: 118, alignment: .leading)
                    Text(item.1)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panelRaised.opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall))
    }

    private var proxyInstructions: some View {
        VStack(alignment: .leading, spacing: 16) {
            if httpProxy?.enabled != true {
                HStack(spacing: 14) {
                    Image(systemName: "power.circle")
                        .font(.system(size: 26))
                        .foregroundStyle(Theme.yellow)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("局域网 HTTP / PAC 代理尚未开启")
                            .font(.system(size: 14, weight: .semibold))
                        Text("开启后即可在手机、电脑的 Wi-Fi 代理中直接填入 PAC 网址或服务器端口，无需修改网关与 DNS。")
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Button(enablingProxy ? "开启中…" : "一键开启服务") {
                        quickEnableHTTPProxy()
                    }
                    .buttonStyle(ActionButtonStyle(tint: Theme.cyan))
                    .disabled(enablingProxy || !model.isConfigured)
                }
                .padding(14)
                .background(Theme.panelRaised)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusSmall).stroke(Theme.yellow.opacity(0.35), lineWidth: Theme.borderWidth))
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall))
            } else {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .top, spacing: 20) {
                        VStack(alignment: .leading, spacing: 14) {
                            if method == "pac" {
                                SetupValue("自动代理 PAC 网址", address == "—" ? "—" : pacURL)
                                Text("在 iOS / macOS / Windows 的代理设置中选择「自动」，粘贴上方 PAC 网址即可按分流规则自动走代理或直连。")
                                    .font(.caption)
                                    .foregroundStyle(Theme.muted)
                            } else {
                                HStack(spacing: 24) {
                                    SetupValue("代理服务器", address)
                                    SetupValue("端口（HTTP / HTTPS 共用）", "\(proxyPort)")
                                }
                                Text("保持设备原来的 IP 与网关，在 Wi-Fi 或浏览器中填写服务器与端口。仅遵循系统/应用代理设置的流量生效。")
                                    .font(.caption)
                                    .foregroundStyle(Theme.muted)
                            }
                            if httpProxy?.auth == "basic" {
                                Label("已开启账号密码认证（免密 IP 除外）", systemImage: "lock.shield")
                                    .font(.caption)
                                    .foregroundStyle(Theme.yellow)
                                HStack(spacing: 24) {
                                    if let user = httpProxy?.username.nonEmpty {
                                        SetupValue("用户名", user)
                                    }
                                    if let pass = model.httpProxyPassword?.nonEmpty {
                                        SetupValue("密码", pass)
                                    } else if httpProxy?.passwordSet == true {
                                        SetupValue("密码", "已设置（请在高级配置修改）", copyable: false)
                                    }
                                }
                            }
                        }
                        Spacer(minLength: 12)
                        if method == "pac", address != "—" {
                            PACQRCodeCard(url: pacURL)
                        }
                    }

                    Divider().overlay(Theme.border.opacity(0.6))

                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.cyan)
                            Text("Clash Verge / Mihomo 订阅链接")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            SetupValue("本机订阅", clashLocalURL)
                            if let clashLANURL {
                                SetupValue("局域网订阅", clashLANURL)
                            }
                        }
                        Text(clashHintText)
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                    }
                }
                .padding(14)
                .background(Theme.panelRaised)
                .overlay(RoundedRectangle(cornerRadius: Theme.radiusSmall).stroke(Theme.border, lineWidth: Theme.borderWidth))
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusSmall))
            }

            DisclosureGroup(isExpanded: $showProxyAdvanced) {
                LANHTTPProxySettingsPanel()
                    .padding(.top, 10)
            } label: {
                Text("高级配置：修改监听端口、账号认证与免密来源 IP")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.muted)
            }
        }
    }

    private var clashHintText: String {
        guard let links = clashLinks else {
            return "直接粘贴到 Clash Verge「订阅 → 导入」即可使用；末尾加 ?mode=gateway 可全交网关分流。"
        }
        if !links.authEnabled {
            return "直接粘贴到 Clash Verge「订阅 → 导入」即可使用；末尾加 ?mode=gateway 可全交网关分流。"
        }
        if links.credentialsEmbeddedInLAN {
            if links.loopbackBypassed {
                return "本机 127.0.0.1 在免密列表内，可直接免密导入；局域网订阅已动态带入当前认证账号与密码（穿透外网使用时将主机与端口替换为隧道地址即可）。末尾加 ?mode=gateway 可全交网关分流。"
            }
            return "当前已开启认证，以上链接已动态带入当前认证账号与密码（穿透外网使用时将主机与端口替换为隧道地址即可）。末尾加 ?mode=gateway 可全交网关分流。"
        }
        return "当前已开启认证；局域网或穿透访问需使用 http://用户名:密码@主机:端口/clash.yaml 格式（按当前设置的账号密码填写）。末尾加 ?mode=gateway 可全交网关分流。"
    }

    private func quickEnableHTTPProxy() {
        enablingProxy = true
        let current = model.status?.httpProxy
        Task {
            defer { enablingProxy = false }
            do {
                _ = try await model.client.setLANHTTPProxy(
                    enabled: true,
                    port: current?.port ?? 17894,
                    auth: current?.auth ?? "none",
                    username: current?.username ?? "",
                    password: nil,
                    authBypassIPs: current?.authBypassIPs ?? []
                )
                model.showNotice("局域网 HTTP / PAC 代理已开启")
                await model.refresh(silent: true)
            } catch {
                model.errorMessage = "开启失败：\(error.localizedDescription)"
            }
        }
    }
}

private struct PACQRCodeCard: View {
    let url: String

    var body: some View {
        VStack(spacing: 6) {
            if let image = makeQRCode(from: url) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 104, height: 104)
                    .padding(7)
                    .background(Color.white)
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 0.8))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            Text("扫码复制 PAC")
                .font(.system(size: 10))
                .foregroundStyle(Theme.muted)
        }
    }

    private func makeQRCode(from string: String) -> NSImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 6, y: 6))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cgImage, size: NSSize(width: 92, height: 92))
    }
}

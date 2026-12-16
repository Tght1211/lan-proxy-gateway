import SwiftUI

struct GatewayReadBanner: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill").foregroundStyle(Theme.yellow)
            Text(model.snapshot.issue?.message ?? "")
                .font(.system(size: 12, weight: .medium))
            Spacer()
            if case .incompatible(let version) = model.snapshot.issue, version < 3 {
                Button("使用当前核心重启") { model.restart() }
                    .disabled(model.isBusy)
            } else {
                Button("重试") { Task { await model.refresh() } }
            }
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

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Theme.coral)
            VStack(alignment: .leading, spacing: 2) {
                if model.isProxyDown {
                    Text("上游代理异常 · 当前策略为\(model.snapshot.policy.label)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text)
                } else {
                    let names = model.stoppedComponents.map(\.name).joined(separator: "、")
                    Text("核心子组件异常：\(names)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.text)
                }
                if model.isProxyDown && !model.stoppedComponents.isEmpty {
                    Text("已停止的组件 · " + model.stoppedComponents.map(\.name).joined(separator: "、"))
                        .font(.caption).foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 8)
            if !model.stoppedComponents.isEmpty {
                Button("网络诊断") { model.openDiagnostics() }
            }
            if model.isProxyDown {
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

struct GatewayStatusLine: View {
    @EnvironmentObject private var model: AppModel
    @State private var proxySheet = false
    @State private var directSheet = false

    private func probeButton(_ exit: String, title: String, show: Binding<Bool>) -> some View {
        let probe = model.stats?.recentProbe(for: exit)
        let failed = (exit == "proxy" && model.isProxyDown) || probe?.ok == false
        let color = failed ? Theme.coral : (probe == nil ? Theme.muted : Theme.lime)
        let result = failed ? "异常" : (probe.map { "\(Int($0.latencyMS.rounded())) ms" } ?? "待检测")
        return Button { show.wrappedValue = true } label: {
            HStack(spacing: 6) {
                Image(systemName: failed ? "exclamationmark.circle.fill" : (probe == nil ? "circle.dashed" : "checkmark.circle.fill"))
                    .foregroundStyle(color)
                Text(title)
                Text(result).monospacedDigit().foregroundStyle(failed ? Theme.coral : Theme.muted)
            }
        }
        .buttonStyle(.plain)
        .help("\(title)出口最近 30 秒内的探测结果，点击查看出口详情")
    }

    private var latestTraffic: TrafficPoint? {
        model.stats?.relay.traffic.last
    }

    var body: some View {
        HStack(spacing: 10) {
            if let status = model.status, status.configured {
                let hotspot = status.accessMode == "hotspot"
                Image(systemName: hotspot ? "wifi" : "network").foregroundStyle(Theme.cyan)
                Text(hotspot ? "Wi-Fi 热点" : "局域网旁路由")
                if let ip = status.gateway.localIP.nonEmpty {
                    Text(ip).monospacedDigit().foregroundStyle(Theme.text)
                    CopyButton(value: ip, label: "网关 IP")
                }
                if status.httpProxy?.enabled == true {
                    Button("PAC") { model.deviceTab = "pac"; model.selectedSection = .devices }
                        .buttonStyle(.plain).foregroundStyle(Theme.cyan).help("查看 PAC 接入地址")
                }
            }
            Spacer(minLength: 4)
            if model.selectedSection != .overview, model.isRunning, let pt = latestTraffic {
                HStack(spacing: 10) {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.down").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.cyan)
                        Text(speed(pt.down)).font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    }
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Theme.upload)
                        Text(speed(pt.up)).font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    }
                }
                .padding(.horizontal, 11)
                .frame(height: 32)
                .help("当前实时下载 / 上传吞吐速度")
                Divider().frame(height: 16)
            }

            if model.stats != nil {
                HStack(spacing: 12) {
                    if model.status?.proxy?.isEmpty == false {
                        probeButton("proxy", title: "代理", show: $proxySheet)
                        Divider().frame(height: 14)
                    }
                    probeButton("direct", title: "直连", show: $directSheet)
                }
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 12)
                .frame(height: 32)
                .fixedSize()
            }

            if model.isConfigured {
                Divider().frame(height: 14)
                Text(model.localSystemProxyConflict != nil && !model.isLocalSystemProxyEnabled ? "系统代理 · 外部接管" : "本机系统代理")
                if model.isTogglingLocalSystemProxy {
                    ProgressView().controlSize(.mini)
                } else {
                    Toggle("本机系统代理", isOn: Binding(
                        get: { model.isLocalSystemProxyEnabled },
                        set: { next in Task { await model.setLocalSystemProxy(next) } }
                    ))
                    .labelsHidden().toggleStyle(.switch).controlSize(.mini)
                    .disabled(model.isBusy || (!model.isRunning && !model.isLocalSystemProxyEnabled))
                    .help(model.localSystemProxyConflict.map { "当前指向 \($0)，开启后切换至本网关" }
                          ?? "切换本机 HTTP / HTTPS 代理 127.0.0.1:\(model.localSystemProxyPortText)")
                }
            }
        }
        .font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.muted)
        .lineLimit(1).padding(.horizontal, 24).frame(height: 38)
        .background(Theme.sidebar).overlay(alignment: .top) { Divider() }
        .sheet(isPresented: $proxySheet) { NetworkSheetContent(destination: .proxy) }
        .sheet(isPresented: $directSheet) { NetworkSheetContent(destination: .direct) }
    }
}

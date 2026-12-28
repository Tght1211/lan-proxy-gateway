import SwiftUI

struct RuntimeControls: View {
    @EnvironmentObject private var model: AppModel
    var body: some View {
        let identity = model.stats.flatMap { $0.health(for: $0.egress)?.egressIdentity }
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
                Text(model.stats?.egress == "proxy" ? "代理出口 IP" : "直连出口 IP")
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
                if let hp = model.status?.httpProxy, hp.enabled {
                    if let ip = model.status?.gateway.localIP.nonEmpty {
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

                    let clashLocalURL = model.clashSubscriptionLinks?.localURL ?? "http://127.0.0.1:\(hp.port)/clash.yaml"
                    Button {
                        model.copyToClipboard(clashLocalURL, label: "Clash 本机订阅")
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Theme.cyan)
                            Text("Clash 订阅")
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                        }
                        .fixedSize()
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Theme.cyan.opacity(0.11))
                        .overlay(Capsule().stroke(Theme.cyan.opacity(0.28), lineWidth: 0.6))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("点击复制本机 Clash 订阅链接：\(clashLocalURL)")
                }

                if let uptime = model.stats?.uptimeSec {
                    Label("运行 \(uptime / 3600) 小时 \(uptime / 60 % 60) 分钟", systemImage: "clock")
                        .font(.callout.monospacedDigit()).foregroundStyle(Theme.muted)
                }
            }
            .fixedSize()
        }
    }

    private func runtimeComponentsAndPolicyRow(components: [ComponentHealth]) -> some View {
        let healthyCount = components.filter { $0.running }.count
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
                    Text("兜底：\(model.snapshot.policy.label)")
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
}

struct StatusChipFlowLayout: Layout {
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
        return CGSize(width: maxRowWidth, height: y + rowHeight)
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

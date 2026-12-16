import SwiftUI

/// The gateway controls stay outside page navigation. A section switch
/// never invokes a core operation, even when the service is offline.
struct ConsoleHeader: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover: AppSection?
    @Environment(\.consolePalette) private var palette

    private var statusColor: Color {
        if model.snapshot.issue != nil { return palette.yellow }
        if !model.isRunning { return palette.muted }
        return model.isProxyDown || !model.stoppedComponents.isEmpty ? palette.coral : palette.lime
    }

    var body: some View {
        HStack(spacing: 16) {
            HStack(spacing: 9) {
                GatewayMark().frame(width: 34, height: 34)
                Text("LAN Proxy").font(.system(size: 18, weight: .bold, design: .rounded)).tracking(-0.5)
            }.help("LAN Proxy Gateway · \(model.appVersion)")
            Spacer(minLength: 2)
            HStack(spacing: 4) {
                ForEach(Array(AppSection.allCases.enumerated()), id: \.element.id) { index, section in
                    let selected = section == (model.selectedSection ?? .overview)
                    Button { model.selectedSection = section } label: {
                        HStack(spacing: 7) {
                            Image(systemName: section.navigationIcon).frame(width: 17)
                            Text(section.rawValue)
                            if section == .rules && model.pendingLearningCount > 0 {
                                Circle().fill(palette.yellow).frame(width: 6, height: 6)
                                    .accessibilityLabel("\(model.pendingLearningCount) 条学习记录待确认")
                            }
                        }
                        .font(.system(size: 13, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? palette.cyan : hover == section ? palette.text : palette.muted)
                        .padding(.horizontal, 13).frame(height: 38)
                        .background(selected ? palette.soft : hover == section ? palette.panelRaised : .clear,
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { over in hover = over ? section : nil }
                    .help("\(section.rawValue)  ⌘\(index + 1)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.fixedSize().animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: model.selectedSection)
            Spacer(minLength: 2)
            HStack(spacing: 8) {
                Button { model.showQuickNavigation = true } label: {
                    Image(systemName: "magnifyingglass")
                }.buttonStyle(ChromeIconStyle()).help("快速查找  ⌘K").accessibilityLabel("快速查找")
                Button { Task { await model.refresh() } } label: {
                    if model.isBusy { ProgressView().controlSize(.mini) }
                    else { Image(systemName: "arrow.clockwise") }
                }.buttonStyle(ChromeIconStyle()).disabled(model.isBusy).help("刷新  ⌘R").accessibilityLabel("刷新")
                Divider().frame(height: 18).padding(.horizontal, 4)
                Menu {
                    Text("LAN Proxy Gateway · \(model.appVersion)")
                    if let uptime = model.stats?.uptimeSec {
                        Text("已运行 \(uptime / 3600) 小时 \(uptime / 60 % 60) 分钟")
                    }
                    Button("网络诊断") { model.openDiagnostics() }
                    Button("复制诊断报告") { model.copyToClipboard(model.buildDiagnosticReport(), label: "诊断报告") }
                    Divider()
                    if model.isRunning {
                        Button("重启核心") { model.restart() }.disabled(model.isBusy)
                        Button("停止核心", role: .destructive) { model.stop() }.disabled(model.isBusy)
                    } else if model.status != nil {
                        Button("启动核心") { model.initializeAndStart() }.disabled(model.isBusy)
                    }
                } label: {
                    Text(model.snapshot.summary).lineLimit(1)
                }
                .menuStyle(.borderlessButton).fixedSize().tint(palette.text)
                .padding(.leading, 16)
                .overlay(alignment: .leading) {
                    Circle().fill(statusColor).frame(width: 7, height: 7).padding(3)
                        .background(statusColor.opacity(0.15), in: Circle())
                        .allowsHitTesting(false)
                }
                .help("核心操作与诊断")
            }
        }
        .padding(.horizontal, 23).frame(height: 64)
        .background(palette.sidebar.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct ChromeIconStyle: ButtonStyle {
    @Environment(\.consolePalette) private var palette
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 14, weight: .medium))
            .frame(width: 32, height: 32)
            .foregroundStyle(palette.text)
            .background(configuration.isPressed ? palette.soft : palette.panelRaised, in: Circle())
            .contentShape(Circle())
    }
}

struct GatewayMark: View {
    @Environment(\.consolePalette) private var palette
    var body: some View {
        let colors = [palette.cyan, palette.blue, palette.upload]
        Canvas { context, size in
            let unit = min(size.width, size.height) / 36
            for i in 0...2 {
                let y = CGFloat(i) * 8 + 7
                var track = Path()
                track.move(to: CGPoint(x: 4*unit, y: (y+4)*unit))
                track.addLine(to: CGPoint(x: 14*unit, y: (y-1)*unit))
                track.addQuadCurve(to: CGPoint(x: 22*unit, y: (y-1)*unit), control: CGPoint(x: 18*unit, y: (y-3)*unit))
                track.addLine(to: CGPoint(x: 32*unit, y: (y+4)*unit))
                context.stroke(track, with: .color(colors[i]),
                               style: StrokeStyle(lineWidth: 5*unit, lineCap: .round, lineJoin: .round))
            }
        }.accessibilityHidden(true)
    }
}

struct WorkspaceTitle<Actions: View>: View {
    @Environment(\.consolePalette) private var palette
    let title: String
    let detail: String
    @ViewBuilder var actions: Actions
    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 23, weight: .bold)).tracking(-0.4)
                if !detail.isEmpty {
                    Text(detail).font(.system(size: 12)).foregroundStyle(palette.muted)
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            actions
        }.frame(maxWidth: .infinity)
    }
}

/// A secondary menu is local to a workspace. The stable destination IDs
/// also power Quick Navigation, history and keyboard shortcuts.
struct WorkspaceRail: View {
    let section: AppSection
    @Binding var selection: String
    @Environment(\.consolePalette) private var palette
    @State private var hovered: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                Text(section.rawValue).font(.system(size: 22, weight: .bold)).padding(.horizontal, 12).padding(.bottom, 15)
                ForEach(ConsoleDestination.all.filter { $0.section == section }) { target in
                    let chosen = selection == target.tab
                    if target.tab == "gateway" || target.tab == "general" || target.tab == "agent" {
                        Divider().padding(.vertical, 9).padding(.horizontal, 10)
                    }
                    Button { selection = target.tab } label: {
                        HStack(spacing: 12) {
                            Image(systemName: target.icon).font(.system(size: 15, weight: .medium))
                                .foregroundStyle(chosen ? palette.cyan : palette.muted).frame(width: 20)
                            Text(target.title).font(.system(size: 13, weight: chosen ? .semibold : .medium)).lineLimit(1)
                            Spacer(minLength: 0)
                            if chosen { Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(palette.cyan) }
                        }
                        .padding(.horizontal, 12).frame(height: 42)
                        .foregroundStyle(chosen || hovered == target.id ? palette.text : palette.muted)
                        .background(chosen ? palette.soft : hovered == target.id ? palette.panelRaised : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 9))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).onHover { hovered = $0 ? target.id : nil }
                        .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 26)
        }
        .frame(width: 220)
        .background(palette.sidebar).overlay(alignment: .trailing) { Divider() }
    }
}

struct EditorSymbol: View {
    @Environment(\.consolePalette) private var palette
    let icon: String

    init(_ icon: String) { self.icon = icon }

    var body: some View {
        Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(palette.cyan)
            .frame(width: 39, height: 39).background(palette.soft, in: RoundedRectangle(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}

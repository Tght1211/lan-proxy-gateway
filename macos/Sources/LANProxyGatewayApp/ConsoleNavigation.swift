import SwiftUI

struct PageTabs: View {
    @Environment(\.consolePalette) private var palette
    let section: AppSection
    @Binding var selection: String
    @State private var hovered: String?

    var body: some View {
        HStack(spacing: 4) {
            ForEach(ConsoleDestination.all.filter { $0.section == section }) { target in
                let active = selection == target.tab
                Button { selection = target.tab } label: {
                    HStack(spacing: 7) {
                        Image(systemName: target.icon).frame(width: 16)
                        Text(target.title)
                    }
                    .font(.system(size: 13, weight: active ? .semibold : .medium))
                    .foregroundStyle(active ? palette.cyan : hovered == target.id ? palette.text : palette.muted)
                    .padding(.horizontal, 15).frame(height: 34)
                    .background(active ? palette.soft : .clear, in: RoundedRectangle(cornerRadius: 9))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { inside in hovered = inside ? target.id : nil }
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(4).background(palette.panel, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.border))
    }
}

struct ConsoleSearch: View {
    @Environment(\.consolePalette) private var palette
    let placeholder: String
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(palette.muted)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain).focused($focused)
                .accessibilityLabel(placeholder)
            if !text.isEmpty {
                Button { text = ""; focused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(palette.muted)
                        .frame(width: 20, height: 24).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("清除搜索")
            }
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 10).frame(height: 32)
        .background(palette.panelRaised, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(focused ? palette.cyan : palette.border))
    }
}

struct QuickNavigation: View {
    @Environment(\.consolePalette) private var palette
    @EnvironmentObject private var model: AppModel
    @State private var query = ""
    @State private var index = 0
    @FocusState private var focused: Bool
    private var matches: [ConsoleDestination] { ConsoleDestination.matching(query) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(palette.cyan)
                TextField("查找页面或功能，如 PAC、诊断、自动学习", text: $query)
                    .textFieldStyle(.plain).focused($focused)
                    .onSubmit { if matches.indices.contains(index) { model.navigate(to: matches[index]) } }
                    .onChange(of: query) { _ in index = 0 }
                Button("取消") { model.showQuickNavigation = false }.keyboardShortcut(.cancelAction)
            }.font(.system(size: 16)).padding(20).background(palette.sidebar)
            Divider()
            if matches.isEmpty {
                EmptyTelemetry(icon: "magnifyingglass", text: "没有匹配的功能，请换个关键词")
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(Array(matches.enumerated()), id: \.element.id) { i, destination in
                                Button { model.navigate(to: destination) } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: destination.icon).frame(width: 30, height: 30)
                                            .foregroundStyle(index == i ? palette.cyan : palette.muted)
                                            .background(index == i ? palette.panel : palette.panelRaised, in: RoundedRectangle(cornerRadius: 8))
                                        Text(destination.title).fontWeight(.medium)
                                        Spacer()
                                        if destination.title != destination.section.rawValue {
                                            Text(destination.section.rawValue).font(.caption).foregroundStyle(palette.muted)
                                        }
                                        Image(systemName: "return").opacity(index == i ? 1 : 0)
                                    }
                                    .padding(.horizontal, 12).frame(height: 46)
                                    .background(index == i ? palette.soft : .clear, in: RoundedRectangle(cornerRadius: 8))
                                    .contentShape(Rectangle())
                                }.buttonStyle(.plain).id(i)
                            }
                        }.padding(8)
                    }
                    .onChange(of: index) { reader.scrollTo($0) }
                    .onChange(of: query) { _ in reader.scrollTo(0, anchor: .top) }
                }
            }
            Divider()
            HStack {
                Text("↑ ↓ 选择     ↩ 打开     Esc 关闭")
                Spacer()
                Text("\(matches.count) 个位置")
            }.font(.caption).foregroundStyle(palette.muted).padding(12)
        }
        .onMoveCommand { direction in
            if direction == .up { index = max(0, index - 1) }
            if direction == .down { index = min(max(0, matches.count - 1), index + 1) }
        }
        .frame(width: 570, height: 490)
        .background(palette.panel).foregroundStyle(palette.text)
        .onAppear { focused = true }
    }
}

import SwiftUI

private func routeName(_ value: String) -> String {
    switch value {
    case "proxy": return "主代理"
    case "direct": return "直连"
    case "reject": return "拒绝"
    default: return value
    }
}

struct RoutingPresetLibrary: View {
    @Environment(\.dismiss) private var dismiss
    let existing: [RoutingRule]
    let defaults: [RuleGroupPreset]
    let insert: (RuleGroupPreset) -> Void
    @State private var query = ""
    @State private var selected = RuleGroupPreset.optional.first?.name ?? ""

    private func matches(_ preset: RuleGroupPreset) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty || preset.name.localizedCaseInsensitiveContains(term)
            || preset.rules.contains { $0.value.localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        let coverage = RoutingCoverage(existing)
        let extra = RuleGroupPreset.optional.filter(matches)
        let standard = defaults.filter(matches)
        let filtered = extra + standard
        let current = filtered.first { $0.name == selected } ?? filtered.first
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                EditorSymbol("square.grid.2x2")
                WorkspaceTitle(title: "内置规则库", detail: "选择服务，核对匹配范围。加入草稿后，点「应用规则」才会生效。") {
                    Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }.padding(18)
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 10) {
                    ConsoleSearch(placeholder: "搜索服务或域名", text: $query)
                    ScrollView {
                        VStack(alignment: .leading, spacing: 3) {
                            section("可选服务", extra, current?.id)
                            section("初始配置", standard, current?.id)
                        }
                    }
                }.padding(14).frame(width: 250).background(Theme.sidebar)
                Divider()
                if let current {
                    preview(current, coverage: coverage)
                } else {
                    VStack(spacing: 12) {
                        Text("没有匹配的服务或域名").foregroundStyle(Theme.muted)
                        Button("清除搜索") { query = "" }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(width: 820, height: 550).foregroundStyle(Theme.text).background(Theme.panel)
        .buttonStyle(StudioButtonStyle())
    }

    @ViewBuilder
    private func section(_ title: String, _ presets: [RuleGroupPreset], _ active: String?) -> some View {
        if !presets.isEmpty {
            Text("\(title) · \(presets.count)").font(.caption.bold()).foregroundStyle(Theme.muted)
                .padding(.top, 8).padding(.bottom, 3).padding(.leading, 9)
            ForEach(presets) { preset in
                let chosen = preset.id == active
                Button { selected = preset.id } label: {
                    HStack {
                        Text(preset.name).lineLimit(1)
                        Spacer()
                        Text("\(preset.rules.count)").font(.caption.monospacedDigit())
                    }.padding(.horizontal, 10).frame(height: 34)
                        .foregroundStyle(chosen ? Theme.cyan : Theme.text)
                        .background(chosen ? Theme.soft : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
    }

    private func preview(_ preset: RuleGroupPreset, coverage: RoutingCoverage) -> some View {
        let items = coverage.preview(preset.rules)
        let additions = items.filter { $0.prior == nil }.count
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(preset.name).font(.title2.bold())
                Spacer()
                StudioTag(text: "可添加 \(additions) 条")
                StudioTag(text: "跳过 \(items.count - additions) 条", tint: Theme.muted)
            }
            Text("新规则按下方顺序追加。已有规则优先，保留原出口与学习标记。")
                .font(.callout).foregroundStyle(Theme.muted)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(items) { item in
                        HStack(spacing: 10) {
                            Image(systemName: item.prior == nil ? "plus.circle" : "minus.circle")
                                .foregroundStyle(item.prior == nil ? Theme.cyan : Theme.muted)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.rule.value).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                                Text(scope(item.rule.type) + " · " + routeName(item.rule.action))
                                    .font(.caption).foregroundStyle(Theme.muted)
                            }
                            Spacer()
                            if let earlier = item.prior {
                                VStack(alignment: .trailing, spacing: 4) {
                                    Text(earlier.number > coverage.count ? "本组已覆盖" : "保留 #\(earlier.number) · \(routeName(earlier.rule.action))")
                                        .foregroundStyle(earlier.rule.action == item.rule.action ? Theme.muted : Theme.yellow)
                                    Text(earlier.rule.value).foregroundStyle(Theme.muted)
                                }.lineLimit(1).font(.caption).help(earlier.rule.group)
                            } else {
                                Text("加入草稿").foregroundStyle(Theme.cyan).font(.callout)
                            }
                        }.padding(.vertical, 10)
                        Divider()
                    }
                }
            }.id(preset.id)
            HStack {
                Text(additions == 0 ? "已有规则覆盖全部目标" : "将追加到全局顺序末尾")
                    .font(.callout).foregroundStyle(Theme.muted)
                Spacer()
                Button("加入草稿（\(additions)）") {
                    insert(preset)
                    dismiss()
                }.buttonStyle(StudioButtonStyle(primary: true)).disabled(additions == 0)
            }
        }.padding(20)
    }

    private func scope(_ type: String) -> String {
        switch type {
        case "domain": return "仅此域名"
        case "domain-suffix": return "域名及子域名"
        case "ip-cidr": return "IP 网段"
        default: return type
        }
    }
}

struct RoutingOverlapSheet: View {
    @Environment(\.dismiss) private var dismiss
    let overlaps: [RoutingCoverage.Overlap]
    let locate: (UUID) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WorkspaceTitle(title: "规则覆盖检查", detail: "检查相同目标和域名后缀。设备策略优先，其他规则按全局序号首次命中。") {
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            HStack(spacing: 12) {
                Text("被覆盖的目标").frame(width: 226, alignment: .leading)
                Text("优先匹配").frame(maxWidth: .infinity, alignment: .leading)
                Text("后续规则").frame(maxWidth: .infinity, alignment: .leading)
            }.font(.caption).foregroundStyle(Theme.muted)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(overlaps) { item in
                        Divider()
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.later.rule.value).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                                    .help(item.later.rule.value)
                                Text(item.differentExit ? "出口不同" : "同一出口")
                                    .font(.caption).foregroundStyle(item.differentExit ? Theme.yellow : Theme.muted)
                            }.frame(width: 226, alignment: .leading)
                            link(item.first)
                            link(item.later)
                        }.padding(.vertical, 10)
                    }
                }
            }
            Text("共 \(overlaps.count) 条被覆盖。点按序号定位规则，检查过程不会修改配置。")
                .foregroundStyle(Theme.muted).font(.callout)
        }.padding(22).frame(width: 800, height: 530).background(Theme.panel)
            .foregroundStyle(Theme.text).buttonStyle(StudioButtonStyle())
    }

    private func link(_ entry: RoutingCoverage.Entry) -> some View {
        Button {
            locate(entry.id)
            dismiss()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text("#\(entry.number)   \(routeName(entry.rule.action))").foregroundStyle(Theme.cyan)
                Text(entry.rule.group.isEmpty ? "未分组" : entry.rule.group).font(.caption).foregroundStyle(Theme.muted)
            }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain).help("\(entry.rule.value) · \(entry.rule.action)")
    }
}

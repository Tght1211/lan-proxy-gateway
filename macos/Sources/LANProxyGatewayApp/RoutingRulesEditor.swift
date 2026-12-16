import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

let ruleGroupPresets: [RuleGroupPreset] = {
    guard let url = Bundle.main.url(forResource: "default_routing", withExtension: "json")
        ?? Bundle.module.url(forResource: "default_routing", withExtension: "json"),
          let data = try? Data(contentsOf: url),
          let rules = try? JSONDecoder().decode([RoutingRule].self, from: data) else { return [] }
    return makeGroupDrafts(rules).map { RuleGroupPreset(name: $0.name, rules: $0.rules) }
}()

struct RoutingRulesEditor: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var groups: [RuleGroupDraft]
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var editorMode = "list"
    @State private var text = ""
    @State private var selectedGroupID: UUID?
    @State private var source = "all"
    @State private var ruleSearch = ""
    @State private var originFilter = "all"
    @State private var rulePage = 0
    @State private var pageSize = 50
    @State private var baselineRules: [RoutingRule]
    @State private var configurationConflict = false
    @State private var ruleOrder: [UUID]
    @State private var externalChanges: [RoutingRuleChange] = []
    @State private var syncNotice: String?
    @State private var review: RoutingReview?
    @State private var showLibrary = false
    @State private var showOverlaps = false

    private let embedded: Bool

    init(rules: [RoutingRule], embedded: Bool = false) {
        self.embedded = embedded
        _groups = State(initialValue: makeGroupDrafts(rules))
        _baselineRules = State(initialValue: rules)
        _ruleOrder = State(initialValue: rules.map(\.id))
    }

    private var flatRules: [RoutingRule] { RoutingDraftOrder.rules(flattenGroups(groups), order: ruleOrder) }
    private var filter: RoutingEditorFilter {
        RoutingEditorFilter(query: ruleSearch, action: source, origin: originFilter)
    }
    private var projection: RoutingEditorProjection {
        RoutingEditorProjection(groups: groups.map { (name: $0.name, rules: $0.rules) }, filter: filter)
    }
    private var visibleIndices: [Int] { projection.visibleGroupIndices }
    private var selectedIndex: Int {
        selectedIndex(in: visibleIndices)
    }

    private func selectedIndex(in indices: [Int]) -> Int {
        guard let id = selectedGroupID, let idx = groups.firstIndex(where: { $0.id == id }), indices.contains(idx) else {
            return indices.first ?? -1
        }
        return idx
    }

    private func filterBinding(_ binding: Binding<String>) -> Binding<String> {
        Binding(get: { binding.wrappedValue }, set: { value in
            binding.wrappedValue = value
            rulePage = 0
        })
    }

    var body: some View {
        let parsed = editorMode == "text" ? parseRuleLines(text) : nil
        let issues = parsed?.skipped ?? []
        let draft = parsed.map { RoutingRuleComparison.aligned($0.rules, to: flatRules) } ?? flatRules
        let overlaps = editorMode == "list" ? RoutingCoverage(draft).overlaps : []
        let localChangeCount = issues.isEmpty ? RoutingRuleComparison.changes(from: baselineRules, to: draft).count : 0
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                if editorMode == "list", !groups.isEmpty {
                    StudioTabs(title: "规则动作筛选", selection: filterBinding($source),
                               items: [("all","全部",""), ("proxy","代理","cloud"), ("direct","直连","globe"), ("reject","拒绝","ban")], compact: true)
                        .help("筛选仅改变显示，应用时保留全部规则及全局顺序。")
                    searchToolbar
                    if source != "all" || !ruleSearch.isEmpty || originFilter != "all" {
                        Button("重置", action: clearFilters)
                    }
                    Divider().frame(height: 22)
                } else {
                    Text(editorMode == "text" ? "文本编辑" : "分流规则").font(.headline)
                    Spacer()
                    if editorMode == "list" { addMenu }
                }
                if editorMode == "list" {
                    Button { showLibrary = true } label: {
                        Label("内置规则库", systemImage: "square.grid.2x2")
                    }.fixedSize().help("预览可选服务，添加到当前草稿")
                }
                StudioTabs(title: "编辑方式", selection: Binding(get: { editorMode }, set: { mode in
                    guard mode != editorMode else { return }
                    if mode == "text" { text = serializeRuleLines(flatRules); editorMode = mode }
                    else if syncTextToDraft() { editorMode = mode }
                }), items: [("list", "列表", ""), ("text", "文本", "")], compact:true)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(Theme.panel)
            Divider().overlay(Theme.border)

            if editorMode == "text" {
                VStack(alignment: .leading, spacing: 8) {
                    Text("正在编辑全部规则，按行从上到下匹配，设备策略优先。每行填写 类型,值,动作，例如 DOMAIN,example.com,PROXY。支持 DOMAIN、DOMAIN-SUFFIX、IP-CIDR、SRC-IP。动作可用 PROXY、PROXY:<节点或组名>、DIRECT、REJECT。省略动作时使用主代理。")
                        .font(.caption).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    TextEditor(text: $text)
                        .font(.system(size: 12, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .scrollIndicators(.hidden)
                        .padding(8)
                        .background(Theme.panel)
                        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.border, lineWidth: 0.8))
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
                    if !issues.isEmpty {
                        Label(issues.prefix(3).joined(separator: " · "), systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(Theme.coral).textSelection(.enabled)
                    } else {
                        Text("用「# == 分组: 名称 ==」开始分组，「# == 未分组 ==」结束分组。保留行尾「# 自动学习」可保留学习标记。")
                            .font(.caption).foregroundStyle(Theme.muted)
                    }
                }
                .padding(20)
            } else if groups.isEmpty {
                VStack(spacing: 12) {
                    EditorSymbol("arrow.triangle.branch")
                    Text("添加第一条分流规则").font(.title3.bold())
                    Text("未配置规则时使用默认出口。可从预设开始，或在「添加」中自定义分组。")
                        .font(.callout).foregroundStyle(Theme.muted)
                    HStack(spacing: 8) {
                        ForEach(ruleGroupPresets.prefix(3), id: \.name) { preset in
                            Button("添加 \(preset.name)") { addPreset(preset) }.buttonStyle(StudioButtonStyle())
                        }
                    }
                    Button { addUngroupedRule() } label: { Label("添加单条规则", systemImage: "plus") }.buttonStyle(StudioButtonStyle())
                    Button { editorMode = "text" } label: { Label("粘贴文本规则", systemImage: "doc.on.clipboard") }.buttonStyle(.plain).font(.caption).foregroundStyle(Theme.cyan)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HSplitView {
                    groupDirectory.frame(minWidth: 170, idealWidth: 234, maxWidth: 285)
                    rulePane.frame(minWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            Divider().overlay(Theme.border)
            VStack(alignment: .leading, spacing: 8) {
                if let saveError {
                    Label(saveError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(Theme.coral).textSelection(.enabled)
                }
                if let syncNotice {
                    Label(syncNotice, systemImage: configurationConflict ? "exclamationmark.arrow.triangle.2.circlepath" : "arrow.triangle.2.circlepath")
                        .font(.caption).foregroundStyle(configurationConflict ? Theme.yellow : Theme.muted)
                }
                HStack(spacing: 8) {
                    Image(systemName: !issues.isEmpty ? "exclamationmark.triangle" : localChangeCount == 0 ? "checkmark.circle" : "pencil.circle.fill")
                        .foregroundStyle(!issues.isEmpty ? Theme.coral : localChangeCount == 0 ? Theme.muted : Theme.yellow)
                    Text(!issues.isEmpty ? "请修正 \(issues.count) 行规则" : localChangeCount == 0 ? "没有未应用的修改" : "\(localChangeCount) 条未应用变更")
                        .font(.caption).foregroundStyle(Theme.muted)
                    Button(configurationConflict ? "查看差异并处理" : "查看变更") { openReview() }
                        .buttonStyle(StudioButtonStyle()).disabled(isSaving)
                    Spacer()
                    Button(embedded ? "撤销我的修改" : "取消") {
                        if embedded {
                            loadLatest(model.status?.routing ?? baselineRules)
                            model.showNotice("已恢复到最近保存的规则")
                        }
                        else { dismiss() }
                    }.buttonStyle(StudioButtonStyle()).disabled(isSaving)
                    Button { save() } label: {
                        if isSaving { ProgressView().controlSize(.small).frame(width: 56) }
                        else { Text("应用规则") }
                    }
                    .buttonStyle(ActionButtonStyle(tint: Theme.cyan))
                    .disabled((editorMode == "list" && hasInvalidRule) || isSaving || model.isBusy || configurationConflict || localChangeCount == 0)
                }
                if !overlaps.isEmpty {
                    Button { showOverlaps = true } label: {
                        HStack {
                            Image(systemName: "exclamationmark.triangle")
                            Text("\(overlaps.count) 条规则被前面的规则覆盖")
                            Text("查看优先级与出口")
                            Image(systemName: "chevron.right")
                        }.font(.callout).foregroundStyle(Theme.yellow).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            .background(Theme.panel)
        }
        .frame(minWidth: embedded ? 0 : 940, maxWidth: embedded ? .infinity : 940, minHeight: embedded ? 0 : 600, maxHeight: embedded ? .infinity : 600).background(Theme.canvasBackground)
        .disabled(isSaving)
        .onChange(of: pageSize) { _ in rulePage = 0 }
        .sheet(isPresented: $showLibrary) {
            RoutingPresetLibrary(existing: flatRules, defaults: ruleGroupPresets, insert: addPreset)
        }
        .sheet(isPresented: $showOverlaps) {
            RoutingOverlapSheet(overlaps: overlaps, locate: locateRule)
        }
        .sheet(item: $review) { snapshot in
            RoutingChangesSheet(review: snapshot) { merged, latest in
                baselineRules = latest
                replaceDraft(merged)
                configurationConflict = false; saveError = nil
                syncNotice = "已合并到草稿，请检查变更后应用。"
            }
        }
        .onReceive(model.$snapshot.map(\.status)) { status in
            guard !isSaving, let latest = status?.routing else { return }
            receiveLatest(latest)
        }
    }

    private var searchToolbar: some View {
        HStack(spacing: 10) {
            ConsoleSearch(placeholder: "搜索分组、域名或 IP", text: filterBinding($ruleSearch))
                .frame(minWidth: 160)
            StudioSelect(title: "规则来源筛选", selection: filterBinding($originFilter),
                         options: [("all", "全部来源"), ("manual", "手动规则"), ("learned", "自动学习")], compact: true)
                .frame(width: 120)
        }
        .help("搜索、来源和出口筛选只改变显示；应用时保留全部规则。")
    }

    private var addMenu: some View {
        Menu {
            if !model.upstreamGroups.isEmpty || !model.namedUpstreams.isEmpty {
                Section("AI 链式分流模板") {
                    ForEach(model.upstreamGroups) { group in
                        Button("AI 常用域名 → 组·\(group.name)") {
                            addPreset(aiChainedPreset(targetName: group.name, actionValue: group.actionValue))
                        }
                    }
                    ForEach(model.namedUpstreams) { upstream in
                        Button("AI 常用域名 → \(upstream.name)") {
                            addPreset(aiChainedPreset(targetName: upstream.name, actionValue: upstream.actionValue))
                        }
                    }
                }
                Divider()
            }
            Button { showLibrary = true } label: { Label("内置规则库…", systemImage: "square.grid.2x2") }
            Divider()
            Button { addCustomGroup(); selectLastGroup() } label: { Label("自定义分组", systemImage: "folder.badge.plus") }
            Button { addUngroupedRule(); selectUngrouped() } label: { Label("单条规则", systemImage: "plus") }
        } label: {
            Label("添加", systemImage: "plus").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.cyan)
                .padding(.horizontal, 8).frame(height: 26).background(Theme.soft, in: Capsule())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("添加规则、分组或预设")
    }

    private var groupDirectory: some View {
        let currentProjection = projection
        let indices = currentProjection.visibleGroupIndices
        let currentSelectedIndex = selectedIndex(in: indices)
        return VStack(spacing: 0) {
            HStack {
                Text("规则组").font(.headline)
                Text("\(indices.count) / \(groups.count)").font(.caption2.monospacedDigit()).foregroundStyle(Theme.muted)
                Spacer()
                addMenu
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            Divider().overlay(Theme.border)
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: 2) {
                    ForEach(indices, id: \.self) { index in
                        groupDirectoryRow(index: index, group: groups[index], selected: index == currentSelectedIndex,
                                          matchingCount: currentProjection.filter.isActive ? currentProjection.ruleIndices[index].count : nil)
                    }
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
            }
            .background(Theme.sidebar)
            Divider()
            Text("匹配 \(currentProjection.matchedCount) / \(currentProjection.totalCount) 条规则")
                .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted).frame(height: 31)
        }
        .background(Theme.sidebar)
        .help("拖动右侧分隔条调整分组栏宽度，完整名称也可悬停查看。")
    }

    @ViewBuilder
    private var rulePane: some View {
        if selectedIndex >= 0 {
            pagedRuleList(groupIndex: selectedIndex)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "line.3.horizontal.decrease.circle").font(.title2)
                Text("没有匹配的规则").font(.callout)
                Button("清除筛选") { clearFilters() }.buttonStyle(StudioButtonStyle())
            }
            .foregroundStyle(Theme.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func pagedRuleList(groupIndex: Int) -> some View {
        let page = projection.page(groupIndex: groupIndex, rules: groups[groupIndex].rules, number: rulePage, pageSize: pageSize)
        return VStack(spacing: 0) {
            groupPaneToolbar(groupIndex: groupIndex)
            Divider().overlay(Theme.border)
            HStack(spacing: 8) {
                Text("顺序").frame(width: 40)
                Text("匹配类型").frame(width: 104, alignment: .leading)
                Text("目标域名 / IP").frame(maxWidth: .infinity, alignment: .leading)
                Text("来源").frame(width: 30)
                Text("出口").frame(width: 112, alignment: .leading)
                Color.clear.frame(width: 22, height: 1)
            }
            .font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.muted)
            .padding(.horizontal, 20).padding(.vertical, 7).background(Theme.panelRaised.opacity(0.5))
            GeometryReader { geometry in
                List {
                    ForEach(page.entries) { entry in
                        ruleRow(number: ruleNumber(groupIndex: groupIndex, ruleIndex: entry.ruleIndex),
                                rule: $groups[groupIndex].rules[entry.ruleIndex], groupIndex: groupIndex,
                                targetWidth: max(110, geometry.size.width - 388))
                            .frame(width: max(0, geometry.size.width - 40))
                            .listRowSeparator(.visible)
                            .listRowSeparatorTint(Theme.border)
                            .listRowBackground(entry.ruleIndex.isMultiple(of: 2) ? Theme.panel.opacity(0.6) : Color.clear)
                            .listRowInsets(EdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12))
                            .moveDisabled(!page.canDragReorder)
                    }
                    .onMove { indices, offset in
                        guard page.canDragReorder else { return }
                        let order = flatRules.map(\.id)
                        groups[groupIndex].rules.move(fromOffsets: indices, toOffset: offset)
                        ruleOrder = RoutingDraftOrder.replacingSlots(order, with: groups[groupIndex].rules.map(\.id))
                    }
                }
                .listStyle(.plain).scrollContentBackground(.hidden)
                .environment(\.defaultMinListRowHeight, 34)
                .scrollIndicators(.visible)
            }
            Divider().overlay(Theme.border)
            HStack(spacing: 8) {
                Text("\(page.firstRecord)–\(page.lastRecord) / \(page.total) 条")
                    .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
                Spacer()
                Picker("每页规则数", selection: $pageSize) {
                    ForEach([25, 50, 100], id: \.self) { size in Text("\(size) / 页").tag(size) }
                }
                .labelsHidden().pickerStyle(.menu).controlSize(.small).frame(width: 88)
                Button { rulePage = page.number - 1 } label: { Image(systemName: "chevron.left") }
                    .disabled(page.number == 0).help("上一页规则")
                Text("\(page.number + 1) / \(page.pageCount)").font(.caption.monospacedDigit())
                Button { rulePage = page.number + 1 } label: { Image(systemName: "chevron.right") }
                    .disabled(page.number + 1 >= page.pageCount).help("下一页规则")
            }
            .buttonStyle(.borderless).padding(.horizontal, 12).padding(.vertical, 8).background(Theme.panel)
            .help("分页只改变显示。筛选或多页时，请用规则更多菜单的上移 / 下移调整真实优先级，避免误排隐藏规则。")
        }
    }

    private func clearFilters() {
        ruleSearch = ""; source = "all"; originFilter = "all"; rulePage = 0
    }

    // MARK: group header (sidebar + pane)

    private func selectLastGroup() { clearFilters(); selectedGroupID = groups.last?.id }
    private func selectUngrouped() {
        clearFilters()
        selectedGroupID = groups.first(where: { $0.name.isEmpty })?.id ?? groups.last?.id
    }

    private func groupDirectoryRow(index: Int, group: RuleGroupDraft, selected: Bool, matchingCount: Int?) -> some View {
        let summary = groupActionSummary(group)
        let color = summary == "mixed" ? Theme.yellow : actionColor(summary)
        return Button {
            selectedGroupID = group.id; rulePage = 0
        } label: {
            HStack(spacing: 8) {
                Image(systemName: summary == "mixed" ? "arrow.triangle.branch" : summary == "reject" ? "nosign" : summary == "direct" ? "globe" : "cloud")
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(color)
                    .frame(width: 33, height: 33).background(color.opacity(0.11), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.name.isEmpty ? "未分组" : group.name)
                        .font(.system(size: 13, weight: selected ? .bold : .semibold))
                        .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                        .lineLimit(1)
                    Text("\(matchingCount.map { "\($0) / " } ?? "")\(group.rules.count) 条 · \(groupActionLabel(group))")
                        .font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 1)
                if selected { Image(systemName: "chevron.right").foregroundStyle(color).font(.caption) }
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? color.opacity(0.14) : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help("\(group.name.isEmpty ? "未分组" : group.name) · \(group.rules.count) 条规则。按分组显示，实际优先级以规则的全局序号为准")
    }

    private func groupActionLabel(_ group: RuleGroupDraft) -> String {
        let s = groupActionSummary(group)
        if s == "mixed" { return "混合" }
        return actionDisplayLabel(s, short: true)
    }

    private func actionDisplayLabel(_ action: String, short: Bool) -> String {
        if action == "proxy" { return short ? "代理" : "上游代理" }
        if action == "direct" { return short ? "直连" : "本机直连" }
        if action == "reject" { return "拒绝" }
        if action.hasPrefix("proxy:") {
            let name = String(action.dropFirst(6))
            if let grp = model.upstreamGroups.first(where: { $0.name == name }) {
                if !grp.enabled {
                    return short ? "组·\(name)(关)" : "节点组·\(name)（已关→主代理）"
                }
                if let active = grp.active, !active.isEmpty {
                    return short ? "组·\(name)(\(active))" : "节点组·\(name)（\(active)）"
                }
                return short ? "组·\(name)" : "节点组·\(name)"
            }
            let isChained = model.namedUpstreams.first(where: { $0.name == name })?.isChained ?? true
            return isChained ? "链式·\(name)" : "节点·\(name)"
        }
        return action
    }

    private func actionOptions(including current: String, short: Bool) -> [(String, String)] {
        var opts: [(String, String)] = [
            ("proxy", short ? "代理" : "上游代理"),
            ("direct", short ? "直连" : "本机直连"),
            ("reject", "拒绝")
        ]
        var seen: Set<String> = ["proxy", "direct", "reject"]
        for g in model.upstreamGroups {
            let val = g.actionValue
            if seen.insert(val).inserted {
                opts.append((val, actionDisplayLabel(val, short: short)))
            }
        }
        for u in model.namedUpstreams {
            let val = u.actionValue
            if seen.insert(val).inserted {
                opts.append((val, u.isChained ? "链式·\(u.name)" : "节点·\(u.name)"))
            }
        }
        if current != "mixed", !current.isEmpty, seen.insert(current).inserted {
            opts.append((current, actionDisplayLabel(current, short: short)))
        }
        return opts
    }

    private func aiChainedPreset(targetName: String, actionValue: String) -> RuleGroupPreset {
        let domains = [
            "openai.com", "chatgpt.com", "oaistatic.com", "oaiusercontent.com",
            "anthropic.com", "claude.ai",
            "gemini.google.com", "generativelanguage.googleapis.com", "aistudio.google.com",
            "perplexity.ai", "cursor.sh", "cursor.com", "x.ai", "grok.com"
        ]
        let groupName = "AI 链式 · \(targetName)"
        return RuleGroupPreset(
            name: groupName,
            rules: domains.map { RoutingRule(type: "domain-suffix", value: $0, action: actionValue, group: groupName) }
        )
    }

    private func groupPaneToolbar(groupIndex: Int) -> some View {
        guard groups.indices.contains(groupIndex) else { return AnyView(EmptyView()) }
        let group = groups[groupIndex]
        let count = group.rules.count
        let first = ruleNumber(groupIndex: groupIndex, ruleIndex: 0)
        let last = count > 0 ? ruleNumber(groupIndex: groupIndex, ruleIndex: count - 1) : first
        let globalRange = count > 0 ? "全局 #\(first)\(count > 1 ? "–\(last)" : "")\(last - first + 1 != count ? "（交错）" : "")" : ""
        return AnyView(
            HStack(spacing: 10) {
                TextField("分组名", text: $groups[groupIndex].name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16, weight: .bold))
                    .frame(minWidth: 90, maxWidth: 180)
                    .help("点按修改分组名称")
                Text("\(count) 条").font(.caption).foregroundStyle(Theme.muted)
                if !globalRange.isEmpty {
                    Text(globalRange).font(.caption2).foregroundStyle(Theme.muted.opacity(0.8))
                        .help("分组仅用于展示，交错规则保留原有全局顺序。手动移动分组才会调整优先级。")
                }
                Spacer()
                HStack(spacing: 6) {
                    Circle().fill(groupActionSummaryColor(group)).frame(width: 7, height: 7)
                    let summary = groupActionSummary(group)
                    StudioSelect(title:"分组动作",selection:groupActionBinding(groupIndex),options:(summary == "mixed" ? [("mixed","混合")]:[])+actionOptions(including: summary, short: false),compact:true).frame(width:124)
                }
                Button {
                    addRule(to: groupIndex)
                } label: {
                    Image(systemName: "plus").font(.system(size: 12, weight: .bold))
                        .frame(width: 26, height: 26).background(Theme.soft, in: Circle())
                }
                .buttonStyle(.plain).foregroundStyle(Theme.cyan).help("向此分组添加规则")
                Button { guard groupIndex > 0 else { return }; moveGroupPriority(groupIndex, offset: -1) } label: {
                    Image(systemName: "arrow.up").font(.system(size: 10))
                        .foregroundStyle(groupIndex > 0 ? Theme.muted : Theme.muted.opacity(0.3))
                }
                .buttonStyle(.plain).disabled(groupIndex == 0).help("上移分组（提高优先级）")
                Button { guard groupIndex < groups.count - 1 else { return }; moveGroupPriority(groupIndex, offset: 1) } label: {
                    Image(systemName: "arrow.down").font(.system(size: 10))
                        .foregroundStyle(groupIndex < groups.count - 1 ? Theme.muted : Theme.muted.opacity(0.3))
                }
                .buttonStyle(.plain).disabled(groupIndex == groups.count - 1).help("下移分组（降低优先级）")
                Button {
                    let id = groups[groupIndex].id
                    groups.remove(at: groupIndex)
                    selectedGroupID = groups.first?.id
                    _ = id
                } label: { Image(systemName: "trash").font(.system(size: 11)).foregroundStyle(Theme.coral.opacity(0.8)) }
                .buttonStyle(.plain).help("删除整个分组及其规则")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Theme.panel)
        )
    }

    @ViewBuilder
    private func groupHeader(groupIndex: Int, group: Binding<RuleGroupDraft>) -> some View {
        HStack(spacing: 8) {
            Button {
                group.wrappedValue.collapsed.toggle()
            } label: {
                Image(systemName: group.wrappedValue.collapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 16)
            }
            .buttonStyle(.plain)
            .help(group.wrappedValue.collapsed ? "展开分组" : "折叠分组")
            if group.wrappedValue.name.isEmpty {
                Text("未分组")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.muted)
            } else {
                TextField("分组名", text: group.name)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12, weight: .bold))
                    .frame(maxWidth: 160)
            }
            Text("\(group.wrappedValue.rules.count) 条")
                .font(.system(size: 10)).foregroundStyle(Theme.muted)
            Spacer()
            HStack(spacing: 6) {
                Circle().fill(groupActionSummaryColor(group.wrappedValue)).frame(width: 7, height: 7)
                Picker("组动作", selection: groupActionBinding(groupIndex)) {
                    let summary = groupActionSummary(group.wrappedValue)
                    if summary == "mixed" {
                        Text("混合").tag("mixed")
                    }
                    ForEach(actionOptions(including: summary, short: false), id: \.0) { opt in
                        Text(opt.1).tag(opt.0)
                    }
                }
                .labelsHidden()
                .help("为该分组的全部规则统一设置动作")
            }
            .frame(width: 128)
            Button {
                groups[groupIndex].rules.append(RoutingRule(type: "domain-suffix", value: "", action: dominantAction(groups[groupIndex])))
                groups[groupIndex].collapsed = false
            } label: {
                Image(systemName: "plus").font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.cyan)
            }
            .buttonStyle(.plain).help("向此分组添加规则")
            Button {
                guard groupIndex > 0 else { return }
                moveGroupPriority(groupIndex, offset: -1)
            } label: {
                Image(systemName: "arrow.up").font(.system(size: 10)).foregroundStyle(groupIndex > 0 ? Theme.muted : Theme.muted.opacity(0.3))
            }
            .buttonStyle(.plain).disabled(groupIndex == 0).help("上移分组（提高优先级）")
            Button {
                guard groupIndex < groups.count - 1 else { return }
                moveGroupPriority(groupIndex, offset: 1)
            } label: {
                Image(systemName: "arrow.down").font(.system(size: 10)).foregroundStyle(groupIndex < groups.count - 1 ? Theme.muted : Theme.muted.opacity(0.3))
            }
            .buttonStyle(.plain).disabled(groupIndex == groups.count - 1).help("下移分组（降低优先级）")
            Button {
                groups.remove(at: groupIndex)
            } label: {
                Image(systemName: "trash").font(.system(size: 10)).foregroundStyle(Theme.coral.opacity(0.8))
            }
            .buttonStyle(.plain).help("删除整个分组及其规则")
        }
        .padding(.horizontal, 4)
    }

    // MARK: rule row

    @ViewBuilder
    private func ruleRow(number: Int, rule: Binding<RoutingRule>, groupIndex: Int, targetWidth: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text("\(number)")
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.muted)
                .frame(width: 40)
                .help("全局优先级 #\(number)，不是当前页的行号")
            StudioSelect(title:"匹配类型",selection:rule.type,options:[("domain","完整域名"),("domain-suffix","域名后缀"),("ip-cidr","IP-CIDR"),("src-ip","设备 IP")],compact:true).frame(width:104)
            TextField(placeholder(for: rule.wrappedValue.type), text: rule.value)
                .textFieldStyle(.plain)
                .font(.system(size: 12, design: .monospaced))
                .padding(.horizontal, 7).frame(width: targetWidth, height: 30)
                .background(Theme.panelRaised.opacity(0.65)).clipShape(RoundedRectangle(cornerRadius: 4))
                .help(rule.wrappedValue.value)
            Text(rule.wrappedValue.learned ? "学习" : "手动")
                .font(.system(size: 11)).foregroundStyle(rule.wrappedValue.learned ? Theme.yellow : Theme.muted)
                .frame(width: 30)
                .help(rule.wrappedValue.learned ? "自动学习规则，保留原有动作与匹配范围" : "明确配置的手动规则")
            actionPill(rule.action)
            Menu {
                Button("上移一条（提高优先级）") { moveRulePriority(rule.wrappedValue.id, in: groupIndex, offset: -1) }
                    .disabled(groups[groupIndex].rules.first?.id == rule.wrappedValue.id)
                Button("下移一条（降低优先级）") { moveRulePriority(rule.wrappedValue.id, in: groupIndex, offset: 1) }
                    .disabled(groups[groupIndex].rules.last?.id == rule.wrappedValue.id)
                Divider()
                Section("移动到分组") {
                    ForEach(Array(groups.enumerated()), id: \.element.id) { targetIndex, target in
                        if targetIndex != groupIndex {
                            Button(target.name.isEmpty ? "未分组" : target.name) {
                                moveRule(rule.wrappedValue.id, from: groupIndex, to: targetIndex)
                            }
                        }
                    }
                    Button("新建分组…") { moveRuleToNewGroup(rule.wrappedValue.id, from: groupIndex) }
                }
                Divider()
                Button(role: .destructive) {
                    let id = rule.wrappedValue.id
                    groups[groupIndex].rules.removeAll { $0.id == id }
                } label: { Label("删除规则", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.muted)
                    .frame(width: 22)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .help("更多操作：调整优先级、移动到分组或删除")
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private func actionPill(_ action: Binding<String>) -> some View {
        let value = action.wrappedValue
        let color = actionColor(value)
        StudioSelect(title:"规则出口",selection:action,options:actionOptions(including: value, short: true),compact:true)
            .frame(width: 112).foregroundStyle(color).tint(color)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
        .help("选择该规则的出口动作（含已配置的链式/扩展节点）")
    }

    // MARK: group helpers

    private func addRule(to groupIndex: Int) {
        guard groups.indices.contains(groupIndex) else { return }
        groups[groupIndex].rules.append(RoutingRule(type: "domain-suffix", value: "", action: dominantAction(groups[groupIndex])))
        clearFilters()
        selectedGroupID = groups[groupIndex].id
        rulePage = (groups[groupIndex].rules.count - 1) / pageSize
    }

    private func moveRulePriority(_ id: UUID, in groupIndex: Int, offset: Int) {
        guard groups.indices.contains(groupIndex),
              let index = groups[groupIndex].rules.firstIndex(where: { $0.id == id }),
              groups[groupIndex].rules.indices.contains(index + offset) else { return }
        let order = flatRules.map(\.id)
        groups[groupIndex].rules.swapAt(index, index + offset)
        ruleOrder = RoutingDraftOrder.replacingSlots(order, with: groups[groupIndex].rules.map(\.id))
        if let position = projection.ruleIndices[groupIndex].firstIndex(of: index + offset) {
            rulePage = position / pageSize
        }
    }

    private func ruleNumber(groupIndex: Int, ruleIndex: Int) -> Int {
        guard groups.indices.contains(groupIndex), groups[groupIndex].rules.indices.contains(ruleIndex) else { return 0 }
        let id = groups[groupIndex].rules[ruleIndex].id
        return (flatRules.firstIndex(where: { $0.id == id }) ?? 0) + 1
    }

    private func groupActionSummary(_ group: RuleGroupDraft) -> String {
        let actions = Set(group.rules.map(\.action))
        return actions.count == 1 ? (actions.first ?? "proxy") : "mixed"
    }

    private func groupActionSummaryColor(_ group: RuleGroupDraft) -> Color {
        let summary = groupActionSummary(group)
        return summary == "mixed" ? Theme.yellow : actionColor(summary)
    }

    private func dominantAction(_ group: RuleGroupDraft) -> String {
        let summary = groupActionSummary(group)
        return summary == "mixed" ? "proxy" : summary
    }

    private func groupActionBinding(_ groupIndex: Int) -> Binding<String> {
        Binding(
            get: {
                guard groups.indices.contains(groupIndex) else { return "proxy" }
                return groupActionSummary(groups[groupIndex])
            },
            set: { newValue in
                guard newValue != "mixed", groups.indices.contains(groupIndex) else { return }
                for i in groups[groupIndex].rules.indices {
                    groups[groupIndex].rules[i].action = newValue
                }
            }
        )
    }

    private func addPreset(_ preset: RuleGroupPreset) {
        let previous = flatRules
        let newRules = RoutingPresetInsertion.rules(preset.rules, excluding: previous)
        guard !newRules.isEmpty else {
            model.showNotice("已有规则覆盖这些目标，已保留原出口")
            return
        }
        ruleOrder = previous.map(\.id) + newRules.map(\.id)
        if let index = groups.firstIndex(where: { $0.name == preset.name }) {
            groups[index].rules.append(contentsOf: newRules)
            groups[index].collapsed = false
        } else {
            groups.append(RuleGroupDraft(name: preset.name, rules: newRules))
        }
        clearFilters()
        selectedGroupID = groups.first { $0.name == preset.name }?.id
        let skipped = preset.rules.count - newRules.count
        model.showNotice("已加入草稿 \(newRules.count) 条" + (skipped > 0 ? "，跳过 \(skipped) 条已有规则" : "") + "，应用后生效")
    }

    private func addCustomGroup() {
        var name = "新分组"
        var counter = 2
        while groups.contains(where: { $0.name == name }) {
            name = "新分组 \(counter)"
            counter += 1
        }
        groups.append(RuleGroupDraft(name: name, rules: [RoutingRule(type: "domain-suffix", value: "", action: "proxy")]))
    }

    private func addUngroupedRule() {
        if let index = groups.firstIndex(where: { $0.name.isEmpty }) {
            groups[index].rules.append(RoutingRule(type: "domain-suffix", value: "", action: "proxy"))
            groups[index].collapsed = false
        } else {
            groups.append(RuleGroupDraft(name: "", rules: [RoutingRule(type: "domain-suffix", value: "", action: "proxy")]))
        }
    }

    private func moveRule(_ id: UUID, from sourceIndex: Int, to targetIndex: Int) {
        guard groups.indices.contains(sourceIndex), groups.indices.contains(targetIndex),
              let ruleIndex = groups[sourceIndex].rules.firstIndex(where: { $0.id == id }) else { return }
        let order = flatRules.map(\.id)
        let rule = groups[sourceIndex].rules.remove(at: ruleIndex)
        groups[targetIndex].rules.append(rule)
        groups[targetIndex].collapsed = false
        ruleOrder = order
        groups[targetIndex].rules = RoutingDraftOrder.rules(groups[targetIndex].rules, order: order)
        if groups[sourceIndex].rules.isEmpty && groups[sourceIndex].name.isEmpty {
            groups.remove(at: sourceIndex)
        }
    }

    private func moveRuleToNewGroup(_ id: UUID, from sourceIndex: Int) {
        guard groups.indices.contains(sourceIndex),
              let ruleIndex = groups[sourceIndex].rules.firstIndex(where: { $0.id == id }) else { return }
        let order = flatRules.map(\.id)
        let rule = groups[sourceIndex].rules.remove(at: ruleIndex)
        var name = "新分组"
        var counter = 2
        while groups.contains(where: { $0.name == name }) {
            name = "新分组 \(counter)"
            counter += 1
        }
        groups.append(RuleGroupDraft(name: name, rules: [rule]))
        ruleOrder = order
        if groups[sourceIndex].rules.isEmpty && groups[sourceIndex].name.isEmpty {
            groups.remove(at: sourceIndex)
        }
    }

    private func locateRule(_ id: UUID) {
        guard let group = groups.first(where: { $0.rules.contains(where: { $0.id == id }) }),
              let rule = group.rules.first(where: { $0.id == id }) else { return }
        clearFilters()
        selectedGroupID = group.id
        ruleSearch = rule.value
    }

    // MARK: save / text sync

    private func replaceDraft(_ rules: [RoutingRule]) {
        let selectedName = selectedIndex >= 0 ? groups[selectedIndex].name : nil
        let existing = groups
        groups = makeGroupDrafts(rules).map { group in
            var copy = group
            if let old = existing.first(where: { $0.name == group.name }) { copy.id = old.id }
            return copy
        }
        ruleOrder = rules.map(\.id)
        if let selectedName { selectedGroupID = groups.first(where: { $0.name == selectedName })?.id }
        text = serializeRuleLines(rules)
    }

    private func loadLatest(_ rules: [RoutingRule]) {
        baselineRules = rules
        replaceDraft(rules)
        configurationConflict = false; saveError = nil; syncNotice = nil
        externalChanges = []
    }

    private func currentDraft() -> [RoutingRule]? {
        if editorMode != "text" { return flatRules }
        let parsed = parseRuleLines(text)
        guard parsed.skipped.isEmpty else { return nil }
        return RoutingRuleComparison.aligned(parsed.rules, to: flatRules)
    }

    private func receiveLatest(_ latest: [RoutingRule]) {
        guard !RoutingRuleComparison.same(baselineRules, latest) else { return }
        externalChanges = RoutingRuleComparison.changes(from: baselineRules, to: latest)
        guard let draft = currentDraft() else {
            syncNotice = "检测到外部更新。请先修正文本格式，再查看差异；草稿已保留。"
            return
        }
        let merge = RoutingRuleMerge(baseline: baselineRules, local: draft, latest: latest)
        configurationConflict = merge.needsResolution
        if merge.needsResolution {
            syncNotice = "有 \(merge.conflicts.count + (merge.orderConflict ? 1 : 0)) 处冲突。点击“查看差异并处理”选择版本，草稿已保留。"
        } else if editorMode == "text" {
            syncNotice = "检测到 \(externalChanges.count) 条外部变更，可查看差异；应用时会合并并保留你的修改。"
        } else if let merged = merge.resolved() {
            baselineRules = merge.latest
            replaceDraft(merged)
            syncNotice = "已同步 \(externalChanges.count) 条外部变更，你的未应用修改已保留。"
        }
    }

    private func openReview() {
        guard let draft = currentDraft() else { _ = syncTextToDraft(); return }
        let latest = model.status?.routing ?? baselineRules
        let hasExternal = !RoutingRuleComparison.same(baselineRules, latest)
        review = RoutingReview(localChanges: RoutingRuleComparison.changes(from: baselineRules, to: draft),
            externalChanges: hasExternal ? RoutingRuleComparison.changes(from: baselineRules, to: latest) : externalChanges,
            merge: hasExternal ? RoutingRuleMerge(baseline: baselineRules, local: draft, latest: latest) : nil)
    }

    private func moveGroupPriority(_ index: Int, offset: Int) {
        let target = index + offset
        guard groups.indices.contains(index), groups.indices.contains(target) else { return }
        let current = flatRules.map(\.id)
        let moved = groups[index].rules.map(\.id)
        let members = Set(moved), anchors = Set(groups[target].rules.map(\.id))
        var order = current.filter { !members.contains($0) }
        let position = offset < 0 ? order.firstIndex(where: { anchors.contains($0) }) : order.lastIndex(where: { anchors.contains($0) }).map { $0 + 1 }
        order.insert(contentsOf: moved, at: position ?? order.count)
        ruleOrder = order
        groups.swapAt(index, target)
    }

    private func save() {
        if editorMode == "text", !syncTextToDraft() { return }
        let draft = flatRules
        saveError = nil; isSaving = true
        Task {
            defer { isSaving = false }
            do {
                // Re-read immediately before writing, including learning updates
                // that arrived since the last UI refresh.
                let fresh = try await model.client.status()
                guard let latest = fresh.routing else { throw GatewayClientError.invalidOutput("无法读取最新规则") }
                let merge = RoutingRuleMerge(baseline: baselineRules, local: draft, latest: latest)
                guard let rules = merge.resolved() else {
                    configurationConflict = true
                    syncNotice = "保存前发现新的冲突，请选择要保留的版本。"
                    review = RoutingReview(localChanges: RoutingRuleComparison.changes(from: baselineRules, to: draft),
                        externalChanges: RoutingRuleComparison.changes(from: baselineRules, to: latest), merge: merge)
                    return
                }
                baselineRules = merge.latest
                replaceDraft(rules)
                let ok = await model.applyRoutingRules(rules, expected: merge.latest)
                if ok {
                    loadLatest(model.status?.routing ?? rules)
                    if !embedded { dismiss() }
                } else {
                    saveError = model.errorMessage ?? "保存失败，请检查规则"
                    await model.refresh(silent: true)
                    if let current = model.status?.routing { receiveLatest(current) }
                }
            } catch { saveError = "保存失败：\(error.localizedDescription)" }
        }
    }

    @discardableResult
    private func syncTextToDraft() -> Bool {
        let result = parseRuleLines(text)
        guard result.skipped.isEmpty else { return false }
        let rules = RoutingRuleComparison.aligned(result.rules, to: flatRules)
        groups = makeGroupDrafts(rules)
        ruleOrder = rules.map(\.id)
        saveError = nil
        return true
    }

    private func placeholder(for type: String) -> String {
		if type == "ip-cidr" { return "例如 192.168.1.0/24" }
		if type == "src-ip" { return "例如 192.168.1.50" }
		return "例如 openai.com"
    }

    private func actionColor(_ action: String) -> Color {
        if action.hasPrefix("proxy:") { return Theme.yellow }
        switch action {
        case "proxy": return Theme.cyan
        case "reject": return Theme.coral
        default: return Theme.lime
        }
    }

    private var hasInvalidRule: Bool { flatRules.contains { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    private func count(_ action: String) -> Int { flatRules.filter { $0.action == action }.count }
}

struct RuleCountChip: View {
    let label: String
    let count: Int
    let color: Color
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text("\(label) \(count)")
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 8).frame(height: 22)
        .background(color.opacity(0.09))
        .clipShape(RoundedRectangle(cornerRadius: 5))
    }
}

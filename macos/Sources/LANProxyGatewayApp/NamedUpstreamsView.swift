import SwiftUI

struct NamedUpstreamsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var editorDraft: NamedUpstreamDraft?
    @State private var groupDraft: UpstreamGroupDraft?
    @State private var testingNames: Set<String> = []
    @State private var testResults: [String: UpstreamTestResult] = [:]
    @State private var actionError: String?

    private var primaryProxyLabel: String {
        model.status?.proxy ?? "\(model.proxyType) \(model.proxyHost):\(model.proxyPort)"
    }

    private var groupedMemberNames: Set<String> {
        Set(model.upstreamGroups.flatMap(\.members))
    }

    private var ungroupedUpstreams: [NamedUpstreamStatus] {
        model.namedUpstreams.filter { !groupedMemberNames.contains($0.name) }
    }

    private func ruleCount(for action: String) -> Int {
        (model.status?.routing ?? []).filter { $0.action == action }.count
    }

    private func groupsContaining(_ upstreamName: String) -> [UpstreamGroupStatus] {
        model.upstreamGroups.filter { $0.members.contains(upstreamName) }
    }

    private func node(named name: String) -> NamedUpstreamStatus? {
        model.namedUpstreams.first { $0.name == name }
    }

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                Panel(padding: 16, accent: Theme.blue) { headerToolbar }

                if let actionError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Theme.coral)
                        Text(actionError)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.coral)
                        Spacer()
                        Button {
                            self.actionError = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(Theme.muted)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Theme.coral.opacity(0.08))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.coral.opacity(0.25), lineWidth: 0.7))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }

                if model.namedUpstreams.isEmpty {
                    emptyStateCard
                } else {
                    ForEach(model.upstreamGroups) { group in
                        groupPanel(group)
                    }

                    if !ungroupedUpstreams.isEmpty {
                        ungroupedNodesPanel
                    }
                }
            }
            .padding(.bottom, 12)
        }
        .sheet(item: $editorDraft) { draft in
            NamedUpstreamEditorSheet(
                draft: draft,
                existingNames: Set(model.namedUpstreams.map(\.name) + model.upstreamGroups.map(\.name)),
                primaryProxyLabel: primaryProxyLabel,
                onSave: { input, originalName in
                    await saveUpstream(input, replacing: originalName)
                }
            )
            .environmentObject(model)
        }
        .sheet(item: $groupDraft) { draft in
            UpstreamGroupEditorSheet(
                draft: draft,
                existingNames: Set(model.namedUpstreams.map(\.name) + model.upstreamGroups.map(\.name)),
                primaryProxyLabel: primaryProxyLabel,
                onSave: { input, originalName, migrateFromMembers in
                    await saveGroup(input, replacing: originalName, migrateFromMembers: migrateFromMembers)
                }
            )
            .environmentObject(model)
        }
    }

    // MARK: - Endpoint summary

    private var headerToolbar: some View {
        HStack(spacing: 12) {
            Image(systemName: "network").font(.system(size: 24)).foregroundStyle(Theme.cyan)
                .frame(width: 48, height: 48).background(Theme.soft, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 5) {
                Text("前置主代理").font(.caption).foregroundStyle(Theme.muted)
                Text(primaryProxyLabel).font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle).help(primaryProxyLabel).textSelection(.enabled)
            }
            Image(systemName: "arrow.right").foregroundStyle(Theme.muted).padding(.horizontal, 8)
            Label("\(model.namedUpstreams.count) 个节点", systemImage: "server.rack").foregroundStyle(Theme.blue)
            Label("\(model.upstreamGroups.count) 个组", systemImage: "square.stack.3d.up").foregroundStyle(Theme.upload)
            Spacer(minLength: 8)

            Button {
                actionError = nil
                groupDraft = UpstreamGroupDraft.newGroup(from: model.namedUpstreams)
            } label: {
                Label("新建分组", systemImage: "folder.badge.plus")
            }
            .buttonStyle(StudioButtonStyle())
            .disabled(model.namedUpstreams.isEmpty)

            Button {
                actionError = nil
                editorDraft = NamedUpstreamDraft.newChain()
            } label: {
                Label("添加节点", systemImage: "plus")
            }
            .buttonStyle(StudioButtonStyle(primary: true))
        }
    }

    // MARK: - Unified Group Panel (Header + Selectable Member Rows)

    private func groupPanel(_ group: UpstreamGroupStatus) -> some View {
        let refCount = ruleCount(for: group.actionValue)
        let activeName = group.active ?? group.members.first ?? ""
        let anyTesting = group.members.contains { testingNames.contains($0) }

        return Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                // Group Header Bar
                HStack(spacing: 12) {
                    Circle()
                        .fill(group.enabled ? Theme.lime : Theme.muted.opacity(0.6))
                        .frame(width: 7, height: 7)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text(group.name)
                                .font(.system(size: 14.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(group.enabled ? Theme.text : Theme.muted)
                            Text("节点组")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(Theme.muted)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Theme.panelRaised)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                            Text("\(refCount) 条规则")
                                .font(.system(size: 11.5))
                                .foregroundStyle(refCount > 0 ? Theme.cyan : Theme.muted)
                        }
                        Text(group.enabled
                             ? (activeName.isEmpty ? "暂无可用成员 · 回退主代理" : "当前生效：\(activeName) · 点击下方节点可随时切换")
                             : "已关闭链式落地 · 关联规则主动降级走主代理（\(primaryProxyLabel)）")
                            .font(.system(size: 11.5))
                            .foregroundStyle(group.enabled ? Theme.muted : Theme.yellow.opacity(0.9))
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if !group.members.isEmpty {
                        Button {
                            for memberName in group.members {
                                if let u = node(named: memberName), !testingNames.contains(u.name) {
                                    runTest(for: u)
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                if anyTesting {
                                    ProgressView().controlSize(.mini)
                                } else {
                                    Image(systemName: "bolt.horizontal")
                                        .font(.system(size: 11))
                                }
                                Text(anyTesting ? "测速中" : "全部测速")
                            }
                        }
                        .buttonStyle(CompactGhostButtonStyle())
                        .disabled(anyTesting)
                    }

                    if refCount > 0 {
                        ruleMigrationMenu(
                            sourceAction: group.actionValue,
                            sourceLabel: group.name,
                            refCount: refCount,
                            allowCreateGroup: false
                        )
                    }

                    Menu {
                        Button {
                            actionError = nil
                            groupDraft = UpstreamGroupDraft(from: group)
                        } label: {
                            Label("编辑分组与成员", systemImage: "pencil")
                        }
                        if refCount > 0 {
                            Divider()
                            Button {
                                actionError = nil
                                Task {
                                    _ = await model.switchRoutingRules(
                                        from: group.actionValue,
                                        to: "proxy",
                                        label: "已将 \(refCount) 条规则切换回主代理"
                                    )
                                }
                            } label: {
                                Label("将 \(refCount) 条规则切换回主代理", systemImage: "arrow.uturn.backward")
                            }
                        }
                        Divider()
                        Button(role: .destructive) {
                            deleteGroup(group, refCount: refCount)
                        } label: {
                            Label("删除分组", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Theme.muted)
                            .frame(width: 28, height: 28)
                            .background(Theme.panelRaised.opacity(0.55))
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("编辑或删除节点组")

                    Toggle("", isOn: Binding(
                        get: { group.enabled },
                        set: { next in
                            actionError = nil
                            Task { _ = await model.setUpstreamGroupEnabled(group: group.name, enabled: next) }
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(model.isBusy)
                    .help(group.enabled ? "关闭后该组链式节点不生效，直接主动降级走主代理" : "开启后恢复走当前选中的链式节点")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .background(Theme.panelRaised.opacity(0.28))

                // Member Node Rows
                if group.members.isEmpty {
                    Text("组内暂无节点，点击右上角「··· → 编辑分组与成员」添加节点。")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.muted)
                        .padding(16)
                } else {
                    ForEach(Array(group.members.enumerated()), id: \.element) { idx, memberName in
                        Divider().overlay(Theme.border.opacity(0.55))
                        if let u = node(named: memberName) {
                            let isSelected = activeName == memberName
                            nodeRow(
                                u,
                                groupContext: (group: group, isSelected: isSelected),
                                isLast: idx == group.members.count - 1
                            )
                        }
                    }
                }
            }
        }
    }

    // MARK: - Ungrouped Nodes Panel (Only shown when standalone nodes exist)

    private var ungroupedNodesPanel: some View {
        Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text(model.upstreamGroups.isEmpty ? "扩展 / 链式节点" : "未分组节点")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("\(ungroupedUpstreams.count) 个")
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.muted)
                    Spacer()
                    if model.upstreamGroups.isEmpty && ungroupedUpstreams.count >= 2 {
                        Button("合并到节点组…") {
                            actionError = nil
                            groupDraft = UpstreamGroupDraft.newGroup(from: model.namedUpstreams)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.cyan)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(Theme.panelRaised.opacity(0.22))

                ForEach(Array(ungroupedUpstreams.enumerated()), id: \.element.id) { idx, u in
                    Divider().overlay(Theme.border.opacity(0.55))
                    nodeRow(u, groupContext: nil, isLast: idx == ungroupedUpstreams.count - 1)
                }
            }
        }
    }

    // MARK: - Sleek Unified Node Row

    private func nodeRow(
        _ u: NamedUpstreamStatus,
        groupContext: (group: UpstreamGroupStatus, isSelected: Bool)?,
        isLast: Bool
    ) -> some View {
        let directRefs = ruleCount(for: u.actionValue)
        let isTesting = testingNames.contains(u.name)
        let result = testResults[u.name]
        let isSelectedActive = (groupContext?.isSelected == true) && (groupContext?.group.enabled == true)
        let isSelectedPaused = (groupContext?.isSelected == true) && (groupContext?.group.enabled == false)

        let metaParts: [String] = {
            var parts: [String] = []
            parts.append(u.isChained ? "经主代理" : "直连节点")
            if let user = u.username, !user.isEmpty {
                parts.append("认证 \(user)")
            }
            if u.tls && u.skipCertVerify {
                parts.append("跳过证书校验")
            }
            if directRefs > 0 {
                parts.append("直指规则 \(directRefs) 条")
            }
            return parts
        }()

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                let nodeLabel = HStack(spacing: 12) {
                        if let ctx = groupContext {
                            Image(systemName: ctx.isSelected
                                  ? (ctx.group.enabled ? "checkmark.circle.fill" : "circle.inset.filled")
                                  : "circle")
                                .font(.system(size: 15))
                                .foregroundStyle(
                                    isSelectedActive ? Theme.cyan :
                                    isSelectedPaused ? Theme.muted : Theme.muted.opacity(0.45)
                                )
                                .frame(width: 18)
                        }

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 8) {
                                Text(u.name)
                                    .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(isSelectedActive ? Theme.text : Theme.text.opacity(groupContext?.group.enabled == false ? 0.65 : 0.92))

                                Text(u.protocolLabel)
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Theme.muted)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Theme.panelRaised.opacity(0.9))
                                    .clipShape(RoundedRectangle(cornerRadius: 4))

                                Text("\(u.host):\(String(u.port))")
                                    .font(.system(size: 12, design: .monospaced))
                                    .foregroundStyle(Theme.muted)
                                    .lineLimit(1)
                            }

                            Text(metaParts.joined(separator: "  ·  "))
                                .font(.system(size: 11))
                                .foregroundStyle(Theme.muted.opacity(0.75))
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                    }
                    .contentShape(Rectangle())
                if let ctx = groupContext {
                    Button {
                        guard !ctx.isSelected else { return }
                        actionError = nil
                        Task { _ = await model.selectUpstreamGroupActive(group: ctx.group.name, member: u.name) }
                    } label: { nodeLabel }
                    .buttonStyle(.plain)
                    .disabled(model.isBusy)
                    .help(ctx.isSelected ? "当前已选中此节点" : "点击切换分组「\(ctx.group.name)」的生效节点为 \(u.name)")
                } else {
                    nodeLabel
                }

                // Right-side Inline Controls (uniform 28pt height)
                if directRefs > 0 {
                    ruleMigrationMenu(
                        sourceAction: u.actionValue,
                        sourceLabel: u.name,
                        refCount: directRefs,
                        allowCreateGroup: true,
                        seedNodeName: u.name
                    )
                }

                // Latency / Test Button
                Button {
                    runTest(for: u)
                } label: {
                    HStack(spacing: 5) {
                        if isTesting {
                            ProgressView().controlSize(.mini)
                            Text("测试中")
                                .foregroundStyle(Theme.cyan)
                        } else if let result {
                            if result.ok, let ms = result.latencyMS {
                                Circle().fill(Theme.lime).frame(width: 5.5, height: 5.5)
                                Text("\(ms) ms")
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(Theme.lime)
                            } else {
                                Circle().fill(Theme.coral).frame(width: 5.5, height: 5.5)
                                Text("失败 · 重测")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(Theme.coral)
                            }
                        } else {
                            Image(systemName: "bolt.horizontal")
                                .font(.system(size: 11))
                            Text("测速")
                        }
                    }
                }
                .buttonStyle(CompactGhostButtonStyle())
                .disabled(isTesting)
                .help(u.isChained ? "通过前置主代理（\(primaryProxyLabel)）测试连通性与落地 IP" : "本机直连测试连通性与落地 IP")

                Button {
                    actionError = nil
                    editorDraft = NamedUpstreamDraft(from: u)
                } label: {
                    Image(systemName: "pencil")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 28, height: 28)
                        .background(Theme.panelRaised.opacity(0.55))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help("编辑节点")

                Button {
                    deleteUpstream(u, refCount: directRefs, memberGroups: groupsContaining(u.name))
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.muted.opacity(0.85))
                        .frame(width: 28, height: 28)
                        .background(Theme.panelRaised.opacity(0.55))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .disabled(model.isBusy)
                .help("删除节点")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            // Quiet 1-line Test Telemetry Strip (no chunky alert box)
            if isTesting {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.turn.down.right")
                        .font(.system(size: 9.5))
                        .foregroundStyle(Theme.muted.opacity(0.7))
                    Text(u.isChained
                         ? "正在经前置主代理（\(primaryProxyLabel)）探测连通性与落地出口 IP…"
                         : "正在直连探测连通性与落地出口 IP…")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.cyan.opacity(0.9))
                }
                .padding(.leading, groupContext == nil ? 16 : 46)
                .padding(.trailing, 16)
                .padding(.bottom, 10)
            } else if let result {
                quietTestResultLine(result, upstream: u, indented: groupContext != nil)
            }
        }
        .background(isSelectedActive ? Theme.cyan.opacity(0.055) : Color.clear)
        .overlay(alignment: .leading) {
            if isSelectedActive {
                Rectangle()
                    .fill(Theme.cyan)
                    .frame(width: 2.5)
            }
        }
    }

    private func quietTestResultLine(_ result: UpstreamTestResult, upstream: NamedUpstreamStatus, indented: Bool) -> some View {
        let viaText = result.via == "proxy"
            ? "经 \(result.viaEndpoint?.nonEmpty ?? primaryProxyLabel)"
            : "直连"
        let showSocksTLSHint = !result.ok
            && upstream.type == "socks5"
            && upstream.tls
            && ((result.error ?? "").localizedCaseInsensitiveContains("tls"))

        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.turn.down.right")
                    .font(.system(size: 9.5))
                    .foregroundStyle(Theme.muted.opacity(0.65))
                if result.ok {
                    if let id = result.egressIdentity {
                        let region = [id.countryCode, id.city].compactMap { $0?.nonEmpty }.joined(separator: " ")
                        let isp = id.isp?.nonEmpty.map { " · \($0)" } ?? ""
                        Text("\(viaText)  ·  落地 IP \(id.ip)\(region.isEmpty ? "" : " · \(region)")\(isp)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                            .textSelection(.enabled)
                            .lineLimit(1)
                    } else {
                        Text("\(viaText)  ·  连通正常")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.muted)
                    }
                } else {
                    Text(result.error ?? "连接失败")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.coral.opacity(0.9))
                        .textSelection(.enabled)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            if showSocksTLSHint {
                Text("提示：多数 SOCKS5 节点为明文协议，请点编辑关闭 TLS 后重测。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Theme.yellow.opacity(0.9))
                    .padding(.leading, 16)
            }
        }
        .padding(.leading, indented ? 46 : 16)
        .padding(.trailing, 16)
        .padding(.bottom, 10)
    }

    // MARK: - Rule Migration Menu (Clean Uniform Height)

    @ViewBuilder
    private func ruleMigrationMenu(
        sourceAction: String,
        sourceLabel: String,
        refCount: Int,
        allowCreateGroup: Bool,
        seedNodeName: String? = nil
    ) -> some View {
        let otherGroups = model.upstreamGroups.filter { $0.actionValue != sourceAction }
        let otherNodes = model.namedUpstreams.filter { $0.actionValue != sourceAction }
        Menu {
            Section("切换全部 \(refCount) 条规则（原位替换，无重复）") {
                ForEach(otherGroups) { grp in
                    Button("切换到节点组：\(grp.name)") {
                        actionError = nil
                        Task {
                            _ = await model.switchRoutingRules(
                                from: sourceAction,
                                to: grp.actionValue,
                                label: "已将 \(refCount) 条规则从「\(sourceLabel)」切换到组「\(grp.name)」"
                            )
                        }
                    }
                }
                ForEach(otherNodes) { node in
                    Button("切换到节点：\(node.name)") {
                        actionError = nil
                        Task {
                            _ = await model.switchRoutingRules(
                                from: sourceAction,
                                to: node.actionValue,
                                label: "已将 \(refCount) 条规则从「\(sourceLabel)」切换到「\(node.name)」"
                            )
                        }
                    }
                }
                Button("切换回主代理（PROXY）") {
                    actionError = nil
                    Task {
                        _ = await model.switchRoutingRules(
                            from: sourceAction,
                            to: "proxy",
                            label: "已将 \(refCount) 条规则从「\(sourceLabel)」切换回主代理"
                        )
                    }
                }
            }

            if !otherGroups.isEmpty || !otherNodes.isEmpty {
                Divider()
                Section("拷贝 \(refCount) 条规则副本（保留原规则）") {
                    ForEach(otherGroups) { grp in
                        Button("拷贝到节点组：\(grp.name)") {
                            actionError = nil
                            Task {
                                _ = await model.copyRoutingRules(
                                    from: sourceAction,
                                    to: grp.actionValue,
                                    label: "已将「\(sourceLabel)」的规则拷贝到组「\(grp.name)」"
                                )
                            }
                        }
                    }
                    ForEach(otherNodes) { node in
                        Button("拷贝到节点：\(node.name)") {
                            actionError = nil
                            Task {
                                _ = await model.copyRoutingRules(
                                    from: sourceAction,
                                    to: node.actionValue,
                                    label: "已将「\(sourceLabel)」的规则拷贝到「\(node.name)」"
                                )
                            }
                        }
                    }
                }
            }

            if allowCreateGroup, let seedNodeName {
                Divider()
                Button {
                    actionError = nil
                    groupDraft = UpstreamGroupDraft.newGroup(from: model.namedUpstreams, preferredActive: seedNodeName)
                } label: {
                    Label("用这 \(refCount) 条规则新建节点组…", systemImage: "folder.badge.plus")
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 10.5))
                Text("迁移规则")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(Theme.text.opacity(0.9))
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(Theme.panelRaised.opacity(0.55))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border.opacity(0.75), lineWidth: 0.7))
            .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(model.isBusy)
        .help("将此出口引用的 \(refCount) 条规则一键切换或拷贝到其他节点/分组")
    }

    // MARK: - Empty State

    private var emptyStateCard: some View {
        Panel(padding: 28) {
            VStack(spacing: 12) {
                Image(systemName: "arrow.triangle.branch")
                    .font(.system(size: 26))
                    .foregroundStyle(Theme.cyan.opacity(0.85))
                Text("还没有配置链式出口节点")
                    .font(.system(size: 14, weight: .semibold))
                Text("支持 HTTP / HTTPS(TLS) / SOCKS5 落地节点与 Clash YAML 一键导入；多个节点可归入节点组统一管理规则。")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
                Button {
                    actionError = nil
                    editorDraft = NamedUpstreamDraft.newChain()
                } label: {
                    Label("添加第一个链式节点", systemImage: "plus")
                }
                .buttonStyle(StudioButtonStyle(primary: true))
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
    }

    // MARK: - Actions

    private func runTest(for upstream: NamedUpstreamStatus) {
        testingNames.insert(upstream.name)
        Task {
            defer { testingNames.remove(upstream.name) }
            let result = await model.testUpstream(upstream.toInput())
            testResults[upstream.name] = result
        }
    }

    private func saveUpstream(_ input: NamedUpstreamInput, replacing originalName: String?) async -> String? {
        var list = model.namedUpstreams.map { $0.toInput() }
        if let originalName, let idx = list.firstIndex(where: { $0.name == originalName }) {
            list[idx] = input
        } else {
            list.append(input)
        }
        let ok = await model.saveUpstreams(list)
        return ok ? nil : (model.errorMessage ?? "保存节点失败")
    }

    private func saveGroup(_ input: UpstreamGroupInput, replacing originalName: String?, migrateFromMembers: [String]) async -> String? {
        var list = model.upstreamGroups.map { $0.toInput() }
        if let originalName, let idx = list.firstIndex(where: { $0.name == originalName }) {
            list[idx] = input
        } else {
            list.append(input)
        }
        let ok = await model.saveUpstreamGroups(list)
        guard ok else {
            return model.errorMessage ?? "保存节点组失败"
        }
        for member in migrateFromMembers {
            let fromAction = "proxy:\(member)"
            if ruleCount(for: fromAction) > 0 {
                _ = await model.switchRoutingRules(
                    from: fromAction,
                    to: "proxy:\(input.name)",
                    label: "已将节点「\(member)」的规则迁移到节点组「\(input.name)」"
                )
            }
        }
        return nil
    }

    private func deleteUpstream(_ target: NamedUpstreamStatus, refCount: Int, memberGroups: [UpstreamGroupStatus]) {
        if !memberGroups.isEmpty {
            let names = memberGroups.map(\.name).joined(separator: "、")
            actionError = "节点「\(target.name)」正属于节点组「\(names)」，请先在对应分组中移除该成员后再删除。"
            return
        }
        if refCount > 0 {
            actionError = "节点「\(target.name)」正被 \(refCount) 条分流规则引用，请先将规则切换到其他节点/分组或主代理后再删除。"
            return
        }
        actionError = nil
        let remaining = model.namedUpstreams.filter { $0.name != target.name }.map { $0.toInput() }
        Task { _ = await model.saveUpstreams(remaining) }
    }

    private func deleteGroup(_ target: UpstreamGroupStatus, refCount: Int) {
        if refCount > 0 {
            actionError = "节点组「\(target.name)」正被 \(refCount) 条分流规则引用，请先通过「迁移规则」将规则切换后再删除。"
            return
        }
        actionError = nil
        let remaining = model.upstreamGroups.filter { $0.name != target.name }.map { $0.toInput() }
        Task { _ = await model.saveUpstreamGroups(remaining) }
    }
}

private struct CompactGhostButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(Theme.text.opacity(0.9))
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(Theme.panelRaised.opacity(configuration.isPressed ? 0.85 : 0.55))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border.opacity(0.75), lineWidth: 0.7))
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .opacity(enabled ? 1 : 0.45)
    }
}

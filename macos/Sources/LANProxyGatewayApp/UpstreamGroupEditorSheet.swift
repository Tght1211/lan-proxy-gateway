import SwiftUI

struct UpstreamGroupEditorSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var draft: UpstreamGroupDraft
    let existingNames: Set<String>
    let primaryProxyLabel: String
    let onSave: (UpstreamGroupInput, String?, [String]) async -> String?

    @State private var isSaving = false
    @State private var errorText: String?

    private var normalizedName: String {
        draft.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func directRuleCount(for nodeName: String) -> Int {
        (model.status?.routing ?? []).filter { $0.action == "proxy:\(nodeName)" }.count
    }

    private var migratableMembers: [String] {
        guard draft.originalName == nil else { return [] }
        return draft.members.filter { directRuleCount(for: $0) > 0 }
    }

    private var migratableRuleCount: Int {
        migratableMembers.reduce(0) { $0 + directRuleCount(for: $1) }
    }

    private var canSave: Bool {
        !normalizedName.isEmpty && !draft.members.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                EditorSymbol("square.stack.3d.up")
                VStack(alignment: .leading, spacing: 3) {
                    Text(draft.originalName == nil ? "新建链式节点组" : "编辑节点组：\(draft.originalName!)")
                        .font(.system(size: 18, weight: .bold))
                    Text("一组共用分流规则；可随时手切生效节点，或关闭开关主动降级走主代理。")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
            }
            .padding(18)
            .background(Theme.panel)
            Divider().overlay(Theme.border)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                        GridRow {
                            fieldLabel("分组代号")
                            TextField("例如 ai 或 us-pool（仅小写字母/数字/-/_）", text: $draft.name)
                                .textFieldStyle(.roundedBorder)
                                .disabled(draft.originalName != nil)
                        }
                        GridRow {
                            fieldLabel("启用状态")
                            Toggle("开启链式转发（关闭后主动降级走主代理 \(primaryProxyLabel)）", isOn: $draft.enabled)
                        }
                        GridRow {
                            fieldLabel("组内成员")
                            VStack(alignment: .leading, spacing: 6) {
                                ForEach(model.namedUpstreams) { node in
                                    let checked = draft.members.contains(node.name)
                                    let count = directRuleCount(for: node.name)
                                    Button {
                                        toggleMember(node.name)
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                                .foregroundStyle(checked ? Theme.cyan : Theme.muted)
                                            Text(node.name)
                                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                            Text("\(node.protocolLabel) · \(node.host):\(node.port)")
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(Theme.muted)
                                                .lineLimit(1)
                                            Spacer()
                                            if count > 0 {
                                                Text("现有 \(count) 条规则")
                                                    .font(.system(size: 10.5))
                                                    .foregroundStyle(Theme.cyan)
                                            }
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(checked ? Theme.cyan.opacity(0.08) : Theme.panelRaised.opacity(0.45))
                                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(checked ? Theme.cyan.opacity(0.35) : Theme.border, lineWidth: 0.7))
                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        GridRow {
                            fieldLabel("当前生效")
                            if draft.members.isEmpty {
                                Text("请至少勾选一个成员节点")
                                    .font(.caption)
                                    .foregroundStyle(Theme.muted)
                            } else {
                                Picker("", selection: $draft.active) {
                                    ForEach(draft.members, id: \.self) { m in
                                        Text(m).tag(m)
                                    }
                                }
                                .labelsHidden()
                                .frame(width: 180)
                            }
                        }
                    }

                    if migratableRuleCount > 0 {
                        Toggle(isOn: $draft.migrateExistingRules) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("保存后自动将所选节点现有的 \(migratableRuleCount) 条规则迁移到此组")
                                    .font(.system(size: 12, weight: .medium))
                                Text("来源节点：\(migratableMembers.joined(separator: "、"))。")
                                    .font(.caption)
                                    .foregroundStyle(Theme.muted)
                            }
                        }
                        .padding(10)
                        .background(Theme.panelRaised.opacity(0.5))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.7))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }

                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(Theme.coral)
                    }
                }
                .padding(18)
            }

            Divider().overlay(Theme.border)
            HStack(spacing: 10) {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(StudioButtonStyle())
                    .disabled(isSaving)
                Button {
                    save()
                } label: {
                    if isSaving { ProgressView().controlSize(.small).frame(width: 56) }
                    else { Text("保存分组") }
                }
                .buttonStyle(StudioButtonStyle(primary: true))
                .disabled(isSaving || !canSave)
            }
            .padding(16)
            .background(Theme.panel)
        }
        .frame(width: 560, height: 440)
        .background(Theme.canvasBackground)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.muted)
            .frame(width: 64, alignment: .trailing)
    }

    private func toggleMember(_ name: String) {
        if let idx = draft.members.firstIndex(of: name) {
            draft.members.remove(at: idx)
        } else {
            draft.members.append(name)
        }
        if !draft.members.contains(draft.active) {
            draft.active = draft.members.first ?? ""
        }
    }

    private func save() {
        guard canSave else {
            errorText = "请填写节点组代号并至少选择一个成员节点。"
            return
        }
        if draft.originalName == nil && existingNames.contains(normalizedName) {
            errorText = "已存在同名节点或节点组「\(normalizedName)」，请更换代号。"
            return
        }
        let active = draft.members.contains(draft.active) ? draft.active : (draft.members.first ?? "")
        let input = UpstreamGroupInput(
            name: normalizedName,
            enabled: draft.enabled,
            active: active,
            members: draft.members
        )
        let migrateList = draft.migrateExistingRules ? migratableMembers : []
        isSaving = true
        errorText = nil
        Task {
            defer { isSaving = false }
            if let err = await onSave(input, draft.originalName, migrateList) {
                errorText = err
            } else {
                dismiss()
            }
        }
    }
}

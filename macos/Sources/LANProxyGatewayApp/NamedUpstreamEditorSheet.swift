import SwiftUI

struct NamedUpstreamEditorSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var draft: NamedUpstreamDraft
    let existingNames: Set<String>
    let primaryProxyLabel: String
    let onSave: (NamedUpstreamInput, String?) async -> String?

    @State private var showYAMLImporter = false
    @State private var yamlSnippet = ""
    @State private var importNote: String?
    @State private var isTesting = false
    @State private var testResult: UpstreamTestResult?
    @State private var isSaving = false
    @State private var errorText: String?

    private var normalizedName: String {
        draft.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func buildInput() -> NamedUpstreamInput? {
        guard let portNum = Int(draft.port.trimmingCharacters(in: .whitespaces)), (1...65535).contains(portNum) else {
            return nil
        }
        let host = draft.host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty, !normalizedName.isEmpty else { return nil }
        return NamedUpstreamInput(
            name: normalizedName,
            type: draft.type,
            host: host,
            port: portNum,
            username: draft.username.trimmingCharacters(in: .whitespacesAndNewlines),
            password: draft.password,
            keepPassword: draft.password.isEmpty && draft.passwordSet,
            tls: draft.tls,
            skipCertVerify: draft.tls && draft.skipCertVerify,
            via: draft.via
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                EditorSymbol("server.rack")
                VStack(alignment: .leading, spacing: 3) {
                    Text(draft.originalName == nil ? "添加链式 / 扩展出口节点" : "编辑节点：\(draft.originalName!)")
                        .font(.system(size: 18, weight: .bold))
                    Text("配置完成后，可直接绑定规则或加入节点组统一切换。")
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }
                Spacer()
                Button(showYAMLImporter ? "收起 YAML 导入" : "从 Clash YAML 导入") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showYAMLImporter.toggle()
                    }
                }
                .buttonStyle(StudioButtonStyle())
            }
            .padding(18)
            .background(Theme.panel)
            Divider().overlay(Theme.border)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 14) {
                    if showYAMLImporter {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("粘贴 Clash / Mihomo 订阅中的 `proxies:` 片段或完整 YAML，自动提取首个 HTTP/HTTPS/SOCKS5 节点：")
                                .font(.caption)
                                .foregroundStyle(Theme.muted)
                            TextEditor(text: $yamlSnippet)
                                .font(.system(size: 11.5, design: .monospaced))
                                .frame(height: 110)
                                .scrollContentBackground(.hidden)
                                .padding(8)
                                .background(Theme.panel)
                                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.8))
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            HStack {
                                if let importNote {
                                    Text(importNote).font(.caption).foregroundStyle(Theme.cyan)
                                }
                                Spacer()
                                Button("解析并填入表单") { parseYAML() }
                                    .buttonStyle(StudioButtonStyle(primary: true))
                                    .disabled(yamlSnippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                        .padding(12)
                        .background(Theme.panelRaised.opacity(0.45))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                        GridRow {
                            fieldLabel("节点代号")
                            TextField("例如 cc 或 ai-us（仅小写字母/数字/-/_）", text: $draft.name)
                                .textFieldStyle(.roundedBorder)
                                .disabled(draft.originalName != nil)
                        }
                        GridRow {
                            fieldLabel("转发方式")
                            Picker("", selection: $draft.via) {
                                Text("链式转发：先经主代理（\(primaryProxyLabel)）再连此节点（推荐）").tag("proxy")
                                Text("直连此节点：本机直接连接该节点").tag("direct")
                            }
                            .labelsHidden()
                        }
                        GridRow {
                            fieldLabel("代理协议")
                            HStack(spacing: 14) {
                                Picker("", selection: $draft.type) {
                                    Text("HTTP / HTTPS").tag("http")
                                    Text("SOCKS5").tag("socks5")
                                }
                                .labelsHidden()
                                .frame(width: 150)
                                .onChange(of: draft.type) { newType in
                                    if newType == "socks5" && draft.originalName == nil {
                                        draft.tls = false
                                    }
                                }
                                Toggle(draft.type == "http" ? "启用 TLS (HTTPS)" : "启用 TLS (SOCKS5 over TLS)", isOn: $draft.tls)
                                if draft.tls {
                                    Toggle("跳过证书校验", isOn: $draft.skipCertVerify)
                                }
                            }
                        }
                        GridRow {
                            fieldLabel("节点地址")
                            HStack(spacing: 8) {
                                TextField("域名或 IP，例如 landing.example.com", text: $draft.host)
                                    .textFieldStyle(.roundedBorder)
                                TextField("端口", text: $draft.port)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 84)
                            }
                        }
                        GridRow {
                            fieldLabel("认证账密")
                            HStack(spacing: 8) {
                                TextField("用户名（可选）", text: $draft.username)
                                    .textFieldStyle(.roundedBorder)
                                SecureField(draft.passwordSet ? "已保存密码，留空保持不变" : "密码（可选）", text: $draft.password)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }
                    }

                    if isTesting {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.mini)
                            Text(draft.via == "proxy"
                                 ? "正在经前置主代理（\(primaryProxyLabel)）测试连通性与落地 IP…"
                                 : "正在直连测试连通性与落地 IP…")
                                .font(.system(size: 11.5))
                                .foregroundStyle(Theme.cyan)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.panelRaised.opacity(0.5))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else if let testResult {
                        let viaText = testResult.via == "proxy"
                            ? "经 \(testResult.viaEndpoint?.nonEmpty ?? primaryProxyLabel)"
                            : "直连"
                        HStack(spacing: 8) {
                            Image(systemName: testResult.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(testResult.ok ? Theme.lime : Theme.coral)
                            if testResult.ok {
                                let latency = testResult.latencyMS.map { "\($0) ms" } ?? "--"
                                let ipInfo = testResult.egressIdentity.map { id -> String in
                                    let region = [id.countryCode, id.city].compactMap { $0?.nonEmpty }.joined(separator: " ")
                                    return " · 出口 IP \(id.ip)\(region.isEmpty ? "" : " (\(region))")"
                                } ?? ""
                                Text("\(viaText) 连通正常（\(latency)）\(ipInfo)")
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(Theme.lime)
                                    .textSelection(.enabled)
                            } else {
                                Text("测试失败：\(testResult.error ?? "未知错误")")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(Theme.coral)
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background((testResult.ok ? Theme.lime : Theme.coral).opacity(0.08))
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
                Button {
                    runInlineTest()
                } label: {
                    HStack(spacing: 5) {
                        if isTesting { ProgressView().controlSize(.mini) }
                        else { Image(systemName: "bolt.horizontal") }
                        Text(isTesting ? "测试中…" : "测试连通与出口 IP")
                    }
                }
                .buttonStyle(StudioButtonStyle())
                .disabled(isTesting || buildInput() == nil)

                Spacer()

                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(StudioButtonStyle())
                    .disabled(isSaving)

                Button {
                    save()
                } label: {
                    if isSaving { ProgressView().controlSize(.small).frame(width: 56) }
                    else { Text("保存节点") }
                }
                .buttonStyle(StudioButtonStyle(primary: true))
                .disabled(isSaving || buildInput() == nil)
            }
            .padding(16)
            .background(Theme.panel)
        }
        .frame(width: 620, height: showYAMLImporter ? 550 : 420)
        .background(Theme.canvasBackground)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Theme.muted)
            .frame(width: 64, alignment: .trailing)
    }

    private func parseYAML() {
        guard let parsed = ClashNodeYAMLParser.parse(yamlSnippet) else {
            importNote = "未识别到有效的 HTTP/HTTPS/SOCKS5 节点，请检查 server 与 port 字段。"
            return
        }
        if draft.originalName == nil {
            draft.name = parsed.name
        }
        draft.type = parsed.type
        draft.host = parsed.host
        draft.port = String(parsed.port)
        draft.username = parsed.username
        draft.password = parsed.password
        draft.tls = parsed.tls
        draft.skipCertVerify = parsed.skipCertVerify
        draft.via = "proxy"
        importNote = "已解析节点 \(parsed.name)（\(parsed.host):\(parsed.port)），默认设为链式转发。"
        errorText = nil
    }

    private func runInlineTest() {
        guard let input = buildInput() else { return }
        isTesting = true
        errorText = nil
        Task {
            defer { isTesting = false }
            testResult = await model.testUpstream(input)
        }
    }

    private func save() {
        guard let input = buildInput() else {
            errorText = "请填写完整的节点代号、地址与端口（1–65535）。"
            return
        }
        if draft.originalName == nil && existingNames.contains(input.name) {
            errorText = "已存在同名节点或节点组「\(input.name)」，请更换代号。"
            return
        }
        isSaving = true
        errorText = nil
        Task {
            defer { isSaving = false }
            if let err = await onSave(input, draft.originalName) {
                errorText = err
            } else {
                dismiss()
            }
        }
    }
}

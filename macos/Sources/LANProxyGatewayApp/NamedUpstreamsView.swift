import SwiftUI

struct ClashParsedNode {
    var name: String
    var type: String
    var host: String
    var port: Int
    var username: String
    var password: String
    var tls: Bool
    var skipCertVerify: Bool
}

enum ClashNodeYAMLParser {
    /// Parses the first HTTP/HTTPS/SOCKS5 node inside a Clash/Mihomo YAML snippet
    /// (supports both full Clash config containing `proxies:` and single-node excerpts).
    static func parse(_ raw: String) -> ClashParsedNode? {
        let lines = raw.components(separatedBy: .newlines)
        var inProxies = !raw.contains("proxies:")
        var fields: [String: String] = [:]
        var startedNode = false

        func commitIfValid() -> ClashParsedNode? {
            guard let host = fields["server"], !host.isEmpty,
                  let portStr = fields["port"], let port = Int(portStr), (1...65535).contains(port) else {
                return nil
            }
            var type = (fields["type"] ?? "http").lowercased()
            var tls = (fields["tls"] ?? "").lowercased() == "true"
            if type == "https" {
                type = "http"
                tls = true
            }
            guard type == "http" || type == "socks5" else { return nil }
            let rawName = (fields["name"] ?? "node")
                .lowercased()
                .map { ch -> Character in
                    if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_") { return ch }
                    return "-"
                }
            let cleaned = String(rawName).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let name = cleaned.isEmpty ? "node" : String(cleaned.prefix(32))
            let skip = (fields["skip-cert-verify"] ?? fields["skip_cert_verify"] ?? "").lowercased() == "true"
            return ClashParsedNode(
                name: name,
                type: type,
                host: host,
                port: port,
                username: fields["username"] ?? "",
                password: fields["password"] ?? "",
                tls: tls,
                skipCertVerify: skip
            )
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            if !rawLine.hasPrefix(" ") && !rawLine.hasPrefix("\t") && !rawLine.hasPrefix("-") {
                if trimmed.hasPrefix("proxies:") {
                    inProxies = true
                    continue
                }
                if inProxies && startedNode {
                    if let parsed = commitIfValid() { return parsed }
                    break
                }
            }
            guard inProxies else { continue }

            var line = trimmed
            if line.hasPrefix("-") {
                if startedNode, let parsed = commitIfValid() {
                    return parsed
                }
                startedNode = true
                fields.removeAll()
                line = String(line.dropFirst()).trimmingCharacters(in: .whitespaces)
                // Handle inline JSON-like Clash format: `- { name: cc, type: http, ... }`
                if line.hasPrefix("{") && line.hasSuffix("}") {
                    let inner = String(line.dropFirst().dropLast())
                    for item in inner.split(separator: ",") {
                        if let colon = item.firstIndex(of: ":") {
                            let k = item[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                            let v = stripYAMLQuotes(String(item[item.index(after: colon)...]))
                            fields[k] = v
                        }
                    }
                    if let parsed = commitIfValid() { return parsed }
                    continue
                }
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = stripYAMLQuotes(String(line[line.index(after: colon)...]))
            if !key.isEmpty && !value.isEmpty {
                startedNode = true
                fields[key] = value
            }
        }
        return commitIfValid()
    }

    private static func stripYAMLQuotes(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if let commentIdx = s.range(of: " #") {
            s = String(s[..<commentIdx.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        if (s.hasPrefix("\"") && s.hasSuffix("\"")) || (s.hasPrefix("'") && s.hasSuffix("'")) {
            if s.count >= 2 {
                s = String(s.dropFirst().dropLast())
            }
        }
        return s
    }
}

struct NamedUpstreamsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var editorDraft: NamedUpstreamDraft?
    @State private var testingNames: Set<String> = []
    @State private var testResults: [String: UpstreamTestResult] = [:]
    @State private var deleteError: String?

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) {
                chainArchitectureBanner
                if let deleteError {
                    Label(deleteError, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(Theme.coral)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Theme.coral.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                if model.namedUpstreams.isEmpty {
                    emptyStateCard
                } else {
                    VStack(spacing: 12) {
                        ForEach(model.namedUpstreams) { upstream in
                            upstreamCard(upstream)
                        }
                    }
                }
            }
            .padding(.bottom, 12)
        }
        .sheet(item: $editorDraft) { draft in
            NamedUpstreamEditorSheet(
                draft: draft,
                existingNames: Set(model.namedUpstreams.map(\.name)),
                onSave: { input, originalName in
                    await saveUpstream(input, replacing: originalName)
                }
            )
            .environmentObject(model)
        }
    }

    private var chainArchitectureBanner: some View {
        Panel(padding: 16, accent: Theme.cyan) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 7) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.cyan)
                            Text("链式与扩展出口节点")
                                .font(.system(size: 14.5, weight: .semibold))
                        }
                        Text("普通流量走主代理（大带宽看视频），AI 等敏感域名可按规则再跳一层走自建干净落地节点；若链式节点不可用，会自动降级回主代理兜底，局域网与本机一次生效。")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Button {
                        deleteError = nil
                        editorDraft = NamedUpstreamDraft.newChain()
                    } label: {
                        Label("添加节点", systemImage: "plus")
                    }
                    .buttonStyle(ActionButtonStyle(tint: Theme.cyan))
                }

                HStack(spacing: 8) {
                    flowPill("设备 / 本机", tint: Theme.muted)
                    Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(Theme.muted)
                    flowPill("主代理 · \(model.status?.proxy ?? "\(model.proxyType) \(model.proxyHost):\(model.proxyPort)")", tint: Theme.cyan)
                    Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(Theme.muted)
                    flowPill("链式落地节点（如 cc）", tint: Theme.yellow)
                    Image(systemName: "arrow.right").font(.system(size: 10)).foregroundStyle(Theme.muted)
                    flowPill("AI 目标站点", tint: Theme.lime)
                }
                .padding(.top, 2)
            }
        }
    }

    private func flowPill(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
            .foregroundStyle(tint == Theme.muted ? Theme.text.opacity(0.85) : tint)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(tint.opacity(0.11))
            .overlay(Capsule().stroke(tint.opacity(0.3), lineWidth: 0.6))
            .clipShape(Capsule())
    }

    private var emptyStateCard: some View {
        Panel(padding: 24) {
            VStack(spacing: 12) {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.cyan.opacity(0.85))
                Text("还没有配置扩展 / 链式出口节点")
                    .font(.system(size: 14, weight: .semibold))
                Text("支持 HTTP / HTTPS(TLS) / SOCKS5 节点，可直接粘贴 Clash YAML 节点配置一键导入，并在「分流规则」里把 AI 域名指向该节点。")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                Button {
                    deleteError = nil
                    editorDraft = NamedUpstreamDraft.newChain()
                } label: {
                    Label("添加第一个链式节点", systemImage: "plus")
                }
                .buttonStyle(ActionButtonStyle(tint: Theme.cyan))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
        }
    }

    private func upstreamCard(_ u: NamedUpstreamStatus) -> some View {
        let refCount = (model.status?.routing ?? []).filter { $0.action == u.actionValue }.count
        let isTesting = testingNames.contains(u.name)
        let result = testResults[u.name]

        return Panel(padding: 16, accent: u.isChained ? Theme.yellow : Theme.cyan) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text(u.name)
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(u.isChained ? Theme.yellow : Theme.cyan)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background((u.isChained ? Theme.yellow : Theme.cyan).opacity(0.13))
                        .clipShape(Capsule())

                    Text(u.protocolLabel)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(Theme.text.opacity(0.9))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Theme.panelRaised)
                        .clipShape(Capsule())

                    Text("\(u.host):\(String(u.port))")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    Button {
                        runTest(for: u)
                    } label: {
                        HStack(spacing: 5) {
                            if isTesting {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "bolt.horizontal.circle")
                            }
                            Text(isTesting ? "测试中…" : "测试连通")
                        }
                    }
                    .buttonStyle(StudioButtonStyle())
                    .disabled(isTesting)

                    Button("编辑") {
                        deleteError = nil
                        editorDraft = NamedUpstreamDraft(from: u)
                    }
                    .buttonStyle(StudioButtonStyle())

                    Button {
                        deleteUpstream(u, refCount: refCount)
                    } label: {
                        Image(systemName: "trash")
                            .foregroundStyle(Theme.coral)
                    }
                    .buttonStyle(StudioButtonStyle())
                    .disabled(model.isBusy)
                    .help(refCount > 0 ? "有 \(refCount) 条规则正在使用此节点" : "删除节点")
                }

                HStack(spacing: 10) {
                    badge(
                        icon: u.isChained ? "link" : "arrow.up.right",
                        text: u.isChained ? "链式转发 · 先经主代理再连此节点" : "直连此节点",
                        tint: u.isChained ? Theme.yellow : Theme.lime
                    )
                    if let user = u.username, !user.isEmpty {
                        badge(icon: "person.badge.key", text: "认证：\(user)\(u.passwordSet ? " · 已存密码" : "")", tint: Theme.muted)
                    }
                    if u.tls && u.skipCertVerify {
                        badge(icon: "checkmark.shield", text: "跳过证书校验", tint: Theme.muted)
                    }
                    badge(icon: "list.bullet", text: "规则引用：\(refCount) 条", tint: refCount > 0 ? Theme.cyan : Theme.muted)
                    Spacer()
                }

                if let result {
                    upstreamTestResultBar(result)
                }
            }
        }
    }

    private func badge(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10))
            Text(text).font(.system(size: 11))
        }
        .foregroundStyle(tint == Theme.muted ? Theme.muted : tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint == Theme.muted ? Theme.panelRaised.opacity(0.6) : tint.opacity(0.11))
        .clipShape(Capsule())
    }

    private func upstreamTestResultBar(_ result: UpstreamTestResult) -> some View {
        HStack(spacing: 8) {
            Image(systemName: result.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(result.ok ? Theme.lime : Theme.coral)
            if result.ok {
                let latency = result.latencyMS.map { "\($0) ms" } ?? "--"
                if let id = result.egressIdentity {
                    let region = [id.countryCode, id.city].compactMap { $0?.nonEmpty }.joined(separator: " · ")
                    Text("连通正常（\(latency)） · 落地出口 IP：\(id.ip)\(region.isEmpty ? "" : " · \(region)")\(id.isp?.nonEmpty.map { " · \($0)" } ?? "")")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.lime)
                        .textSelection(.enabled)
                } else {
                    Text("连通正常（\(latency)）")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(Theme.lime)
                }
            } else {
                Text("连接失败：\(result.error ?? "未知错误")")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.coral)
                    .textSelection(.enabled)
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background((result.ok ? Theme.lime : Theme.coral).opacity(0.09))
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }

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

    private func deleteUpstream(_ target: NamedUpstreamStatus, refCount: Int) {
        if refCount > 0 {
            deleteError = "节点「\(target.name)」正被 \(refCount) 条分流规则引用，请先在「分流规则」里修改或删除对应规则后再移除。"
            return
        }
        deleteError = nil
        let remaining = model.namedUpstreams.filter { $0.name != target.name }.map { $0.toInput() }
        Task { _ = await model.saveUpstreams(remaining) }
    }
}

struct NamedUpstreamDraft: Identifiable {
    let id = UUID()
    let originalName: String?
    var name: String
    var type: String
    var host: String
    var port: String
    var username: String
    var password: String
    var passwordSet: Bool
    var tls: Bool
    var skipCertVerify: Bool
    var via: String

    static func newChain() -> NamedUpstreamDraft {
        NamedUpstreamDraft(
            originalName: nil,
            name: "",
            type: "http",
            host: "",
            port: "4443",
            username: "",
            password: "",
            passwordSet: false,
            tls: true,
            skipCertVerify: false,
            via: "proxy"
        )
    }

    init(originalName: String?, name: String, type: String, host: String, port: String, username: String, password: String, passwordSet: Bool, tls: Bool, skipCertVerify: Bool, via: String) {
        self.originalName = originalName
        self.name = name
        self.type = type
        self.host = host
        self.port = port
        self.username = username
        self.password = password
        self.passwordSet = passwordSet
        self.tls = tls
        self.skipCertVerify = skipCertVerify
        self.via = via
    }

    init(from status: NamedUpstreamStatus) {
        self.originalName = status.name
        self.name = status.name
        self.type = status.type
        self.host = status.host
        self.port = String(status.port)
        self.username = status.username ?? ""
        self.password = ""
        self.passwordSet = status.passwordSet
        self.tls = status.tls
        self.skipCertVerify = status.skipCertVerify
        self.via = status.via
    }
}

private struct NamedUpstreamEditorSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State var draft: NamedUpstreamDraft
    let existingNames: Set<String>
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
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(draft.originalName == nil ? "添加链式 / 扩展出口节点" : "编辑节点：\(draft.originalName!)")
                        .font(.title3.weight(.semibold))
                    Text("配置完成后，可在「分流规则」里为指定域名选择此出口。")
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
                                    .buttonStyle(ActionButtonStyle(tint: Theme.cyan))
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
                                Text("链式转发：先经主代理再连此节点（推荐）").tag("proxy")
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
                                Toggle("启用 TLS (HTTPS)", isOn: $draft.tls)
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

                    if let testResult {
                        HStack(spacing: 8) {
                            Image(systemName: testResult.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(testResult.ok ? Theme.lime : Theme.coral)
                            if testResult.ok {
                                let latency = testResult.latencyMS.map { "\($0) ms" } ?? "--"
                                let ipInfo = testResult.egressIdentity.map { id -> String in
                                    let region = [id.countryCode, id.city].compactMap { $0?.nonEmpty }.joined(separator: " · ")
                                    return " · 出口 IP：\(id.ip)\(region.isEmpty ? "" : " (\(region))")"
                                } ?? ""
                                Text("连通正常（\(latency)）\(ipInfo)")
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
                        .background((testResult.ok ? Theme.lime : Theme.coral).opacity(0.09))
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
                        else { Image(systemName: "bolt.horizontal.circle") }
                        Text(isTesting ? "测试中…" : "测试连通与出口 IP")
                    }
                }
                .buttonStyle(StudioButtonStyle())
                .disabled(isTesting || buildInput() == nil)

                Spacer()

                Button("取消") { dismiss() }
                    .buttonStyle(StudioButtonStyle())
                    .disabled(isSaving)

                Button {
                    save()
                } label: {
                    if isSaving { ProgressView().controlSize(.small).frame(width: 56) }
                    else { Text("保存节点") }
                }
                .buttonStyle(ActionButtonStyle(tint: Theme.cyan))
                .disabled(isSaving || buildInput() == nil)
            }
            .padding(16)
            .background(Theme.panel)
        }
        .frame(width: 600, height: showYAMLImporter ? 540 : 410)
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
            errorText = "已存在同名节点「\(input.name)」，请更换代号。"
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

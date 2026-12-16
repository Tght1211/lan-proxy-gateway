import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AgentSkillSettingsPanel: View {
    @EnvironmentObject private var model: AppModel
    @State private var exporting = false
    @State private var exportedURL: URL?
    @State private var message = ""

    private var installPrompt: String {
        let archive = exportedURL?.path ?? "我提供的 lan-proxy-gateway-skill.zip"
        let executable = model.client.bundledEngineURL?.path ?? "gateway"
        return """
        请把 \(archive) 中的 lan-proxy-gateway 目录安装或更新为你可使用的 Skill，保留 SKILL.md、references 和 scripts 目录。
        网关运行在这台电脑上，CLI 路径是：\(executable)
        安装后阅读新版 Skill，先检查版本，再通过 scripts/gateway_inspect.py 获取 agent snapshot 的摘要（没有 Python 3 时在本地解析快照）。学习记录可能有数千条，请按状态、服务、路由和规则范围分类并分页，不要整份输出。先不要更改配置；后续按我的具体要求控制网关。
        """
    }

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 14) {
                Label("外部 Agent Skill", systemImage: "sparkles").font(.system(size: 17, weight: .bold))
                Text("使用自己的 AI Agent 查询和管理网关，应用无需配置模型或 API Key。")
                    .font(.callout).foregroundStyle(Theme.muted)
                HStack(spacing: 12) {
                    ForEach(Array(["导出 Skill ZIP", "把文件和说明交给 Agent", "安装后通过对话管理"].enumerated()), id: \.offset) { index, text in
                        VStack(alignment: .leading, spacing: 10) {
                            Text("0\(index + 1)").font(.system(size: 21, weight: .bold, design: .rounded)).foregroundStyle(Theme.cyan)
                            Text(text).font(.callout)
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.panelRaised, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
                Text("Agent 需支持 SKILL.md，并能在网关所在电脑执行命令。Skill 含只读摘要与分类分页工具，不包含本机配置或密码。软件更新后请重新导出并同步更新 Agent 的 Skill。")
                    .font(.caption).foregroundStyle(Theme.muted)
                HStack {
                    Button(exporting ? "导出中…" : "导出 Skill ZIP") { export() }
                        .buttonStyle(ActionButtonStyle(tint: Theme.cyan)).disabled(exporting)
                    Button("复制安装说明") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(installPrompt, forType: .string)
                        message = "安装说明已复制"
                    }.buttonStyle(StudioButtonStyle())
                    if let exportedURL {
                        Button("显示文件") { NSWorkspace.shared.activateFileViewerSelecting([exportedURL]) }
                            .buttonStyle(StudioButtonStyle())
                    }
                    Spacer()
                }
                if !message.isEmpty { Text(message).font(.caption).foregroundStyle(Theme.muted) }
            }
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.title = "导出外部 Agent Skill"
        panel.nameFieldStringValue = "lan-proxy-gateway-skill.zip"
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exporting = true
        Task {
            defer { exporting = false }
            do {
                _ = try await model.client.exportAgentSkill(to: url)
                exportedURL = url
                message = "已导出。将 ZIP 和安装说明交给你的 Agent。"
            } catch { message = "导出失败：\(error.localizedDescription)" }
        }
    }
}

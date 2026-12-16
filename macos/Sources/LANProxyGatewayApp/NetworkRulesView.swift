import SwiftUI

struct NetworkRulesView: View {
    @EnvironmentObject private var model: AppModel
    private var tab: String { model.rulesTab }
    private var subtitle: String {
        switch tab {
        case "upstreams": return "管理额外的代理节点，按组切换规则使用的出口。"
        case "learning": return "检查自动学习结果，确认或撤销建议的分流方式。"
        default: return "设备策略优先，再按全局序号匹配第一条规则。"
        }
    }
    @State private var initialRules: [RoutingRule]?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WorkspaceTitle(title: "配置规则", detail: subtitle) {
                PageTabs(section: .rules, selection: $model.rulesTab)
            }.padding(.horizontal, 22).padding(.top, 18)
            ZStack {
                // Keep the editor alive when switching tabs, preserving unsaved text/list drafts.
                if let initialRules {
                    RoutingRulesEditor(rules: initialRules, embedded: true)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
                        .overlay(RoundedRectangle(cornerRadius: Theme.radius).stroke(Theme.border))
                        .padding(.horizontal, 22).padding(.bottom, 22)
                        .opacity(tab == "rules" ? 1 : 0)
                        .disabled(tab != "rules")
                        .allowsHitTesting(tab == "rules")
                        .accessibilityHidden(tab != "rules")
                } else if tab == "rules" && model.snapshot.issue == nil { ProgressView("读取规则…") }
                if tab == "upstreams" {
                    NamedUpstreamsView()
                        .padding(.horizontal, 22)
                        .padding(.bottom, 22)
                        .background(Color.clear)
                }
                if tab == "learning" {
                    NetworkLearningView(fillHeight: true)
                        .padding(.horizontal, 22)
                        .padding(.bottom, 22)
                        .background(Color.clear)
                }
            }
        }.onReceive(model.$snapshot.map(\.status)) { status in
            if initialRules == nil, let status { initialRules = status.routing ?? [] }
        }
    }
}

struct NetworkLearningView: View {
    @EnvironmentObject private var model: AppModel
    var fillHeight = false
    @State private var editRules = false
    @State private var showSettings = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if fillHeight {
                Panel(padding: 16) {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles").foregroundStyle(Theme.upload).font(.title2)
                            .frame(width: 48, height: 48).background(Theme.upload.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("自动学习").font(.system(size: 17, weight: .bold))
                            Text("\(model.pendingLearningCount) 条记录待确认").font(.callout).foregroundStyle(Theme.muted)
                        }
                        let enabled = model.stats?.fallback?.settings?.enabled
                        Text(enabled.map { $0 ? "已开启" : "已关闭" } ?? "状态未知")
                            .font(.callout).foregroundStyle(enabled == true ? Theme.lime : Theme.muted)
                        Spacer()
                        Button("调整学习策略") { showSettings = true }
                            .buttonStyle(StudioButtonStyle())
                            .disabled(enabled == nil)
                    }
                }
                Panel(fillHeight: true) {
                    FallbackLearningPopover(onEditRules: { model.rulesTab = "rules" }, embedded: true, fillHeight: true)
                }
            } else {
                LearningSettingsView()
                Panel {
                    VStack(alignment: .leading, spacing: 12) {
                        FallbackLearningPopover(onEditRules: { editRules = true }, embedded: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: .topLeading)
        .sheet(isPresented: $showSettings) {
            SheetFrame(title: "自动学习策略", sizing: .settings) {
                LearningSettingsView(embedded: true)
            }
        }
        .sheet(isPresented: $editRules) { RoutingRulesEditor(rules: model.status?.routing ?? []) }
    }
}

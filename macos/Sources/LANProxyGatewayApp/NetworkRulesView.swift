import SwiftUI

struct NetworkRulesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var tab = "rules"
    @State private var initialRules: [RoutingRule]?
    var body: some View {
        VStack(alignment:.leading,spacing:18) {
            StudioTabs(title: "规则配置分类", selection: $tab, items: [
                ("rules", "分流规则", "list.bullet.rectangle"),
                ("upstreams", "链式出口", "arrow.triangle.branch"),
                ("learning", "自学习", "sparkles")
            ]).padding(.horizontal,22).padding(.top,16)
            ZStack {
                // Keep the editor alive when switching tabs, preserving unsaved text/list drafts.
                if let initialRules { RoutingRulesEditor(rules:initialRules,embedded:true)
                    .opacity(tab == "rules" ? 1:0).allowsHitTesting(tab == "rules").accessibilityHidden(tab != "rules").clipShape(RoundedRectangle(cornerRadius:12)).overlay(RoundedRectangle(cornerRadius:12).stroke(Theme.border,lineWidth:0.8)).padding(.horizontal,22).padding(.bottom,22)
                } else { ProgressView("读取规则…") }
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
        }.onReceive(model.$status) { status in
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
                Panel {
                    DisclosureGroup(isExpanded: $showSettings) {
                        LearningSettingsView(embedded: true)
                            .padding(.top, 12)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles").foregroundStyle(Theme.cyan)
                            Text("自动学习策略参数").font(.system(size: 13.5, weight: .semibold))
                            let enabled = model.stats?.fallback?.settings?.enabled ?? true
                            Text(enabled ? "已开启" : "已关闭")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(enabled ? Theme.lime : Theme.muted)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background((enabled ? Theme.lime : Theme.muted).opacity(0.12))
                                .clipShape(Capsule())
                            Spacer()
                            Text(showSettings ? "收起参数" : "展开配置")
                                .font(.caption)
                                .foregroundStyle(Theme.muted)
                        }
                    }
                }
                Panel(fillHeight: true) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("学习记录").font(.headline)
                        FallbackLearningPopover(onEditRules: { editRules = true }, embedded: true, fillHeight: true)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            } else {
                LearningSettingsView()
                Panel {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("学习记录").font(.headline)
                        FallbackLearningPopover(onEditRules: { editRules = true }, embedded: true)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: .topLeading)
        .sheet(isPresented: $editRules) { RoutingRulesEditor(rules: model.status?.routing ?? []) }
    }
}

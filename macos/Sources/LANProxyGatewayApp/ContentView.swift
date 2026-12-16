import AppKit
import SwiftUI

private struct NetworkPageActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var networkPageActive: Bool {
        get { self[NetworkPageActiveKey.self] }
        set { self[NetworkPageActiveKey.self] = newValue }
    }
}

struct ContentView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var pageCache = AppSectionCache()

    var body: some View {
        // Retain the identity of cached pages and their in-progress edits.
        if Theme.palette.id != model.themeID { Theme.palette = ThemePalette.named(model.themeID) }
        return mainView
            .sheet(isPresented: $model.showQuickNavigation) { QuickNavigation().environmentObject(model) }
            .environment(\.consolePalette, Theme.palette)
            .fontDesign(Theme.palette.fontDesign)
            .preferredColorScheme(Theme.palette.isDark ? .dark : .light)
    }

    private var mainView: some View {
        workspace
        .tint(Theme.cyan)
        .foregroundStyle(Theme.text)
        .buttonStyle(StudioButtonStyle())
        .alert("操作失败", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("关闭", role: .cancel) { model.errorMessage = nil }
        } message: { Text(model.errorMessage ?? "未知错误") }
        .overlay(alignment: .bottom) {
            if let notice = model.notice { NoticeBar(text: notice).padding(.bottom, 16).allowsHitTesting(false) }
        }
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            ConsoleHeader()
            if model.snapshot.issue != nil { GatewayReadBanner() }
            if model.isProxyDown || !model.stoppedComponents.isEmpty { EgressHealthBanner() }
            if model.shouldShowLocalProxyConflictBanner { LocalProxyConflictBanner() }
            detail.disabled(model.status == nil && model.selectedSection != .overview)
            GatewayStatusLine()
        }
        .background(Theme.canvasBackground.ignoresSafeArea())
    }

    private var detail: some View {
        let selected = model.selectedSection ?? .overview
        return ZStack(alignment: .top) {
            ForEach(pageCache.sections(including: selected)) { section in
                NetworkSectionPage(section: section)
                    .environment(\.networkPageActive, section == selected)
                    .transaction { $0.animation = nil }
                    .opacity(section == selected ? 1 : 0)
                    .zIndex(section == selected ? 1 : 0)
                    .allowsHitTesting(section == selected)
                    .accessibilityHidden(section != selected)
                    .animation(reducedMotion ? nil : .easeOut(duration: 0.12), value: selected)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipped()
        .onAppear { pageCache.visit(selected) }
        .onChange(of: selected) { pageCache.visit($0) }
    }
}

private struct NetworkSectionPage: View {
    let section: AppSection

    @ViewBuilder var body: some View {
        switch section {
        case .overview: NetworkOverviewView()
        case .rules: NetworkRulesView()
        case .devices: NetworkDevicesView()
        case .connections: ConnectionsView()
        case .settings: SettingsView()
        }
    }
}

// Layout rule: every content page either uses ScrollPage (scrollable, panels
// stack freely) or is a full-height page where ONLY flexible views (Table,
// TextEditor) absorb remaining space. Fixed-height stacks that can outgrow
// the window overflow-center and shove the whole split view off screen.
struct ScrollPage<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 16) { content }
                .padding(22)
                .frame(maxWidth: .infinity)
        }
    }
}

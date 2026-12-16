import AppKit
import SwiftUI

@MainActor
final class MainWindowCoordinator {
    static let shared = MainWindowCoordinator()

    private var openWindowHandler: (() -> Void)?

    func register(openWindow: @escaping () -> Void) {
        openWindowHandler = openWindow
    }

    func openMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let existing = mainWindow() {
            if existing.isMiniaturized {
                existing.deminiaturize(nil)
            }
            existing.makeKeyAndOrderFront(nil)
            return
        }
        guard let openWindowHandler else { return }
        openWindowHandler()
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            if let created = self.mainWindow() {
                if created.isMiniaturized {
                    created.deminiaturize(nil)
                }
                created.makeKeyAndOrderFront(nil)
            }
        }
    }

    private func mainWindow() -> NSWindow? {
        let candidates = NSApp.windows.filter { window in
            window.canBecomeMain &&
            !(window is NSPanel) &&
            !window.className.contains("NSStatusBar")
        }
        return candidates.first { window in
            window.identifier?.rawValue.contains("main") == true || window.title == "LAN Proxy Gateway"
        } ?? candidates.first
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            MainWindowCoordinator.shared.openMainWindow()
        }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

private struct MainWindowRootView: View {
    @ObservedObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ContentView()
            .environmentObject(model)
            .frame(minWidth: 1080, minHeight: 700)
            .onAppear {
                MainWindowCoordinator.shared.register { [openWindow] in
                    openWindow(id: "main")
                }
                StatusBarController.shared.install(model: model)
            }
            .task {
                MainWindowCoordinator.shared.register { [openWindow] in
                    openWindow(id: "main")
                }
                StatusBarController.shared.install(model: model)
            }
    }
}

@main
struct LANProxyGatewayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    init() {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns")
            ?? Bundle.module.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: url) {
            NSApplication.shared.applicationIconImage = icon
        }
    }

    var body: some Scene {
        Window("LAN Proxy Gateway", id: "main") {
            MainWindowRootView(model: model)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 820)
        .commands {
            CommandMenu("导航与操作") {
                ForEach(Array(AppSection.allCases.enumerated()), id: \.element.id) { index, section in
                    Button(section.rawValue) {
                        model.selectedSection = section
                        MainWindowCoordinator.shared.openMainWindow()
                    }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
                }
                Divider()
                Button("打开控制台") {
                    MainWindowCoordinator.shared.openMainWindow()
                }
                .keyboardShortcut("0", modifiers: .command)
                Button("快速查找…") {
                    MainWindowCoordinator.shared.openMainWindow()
                    model.showQuickNavigation = true
                }
                .keyboardShortcut("k", modifiers: .command)
                Button("刷新状态") {
                    Task { await model.refresh() }
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }
    }
}

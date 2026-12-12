import AppKit
import Combine
import SwiftUI

/// 菜单栏图标（与 App 品牌一致的四节点拓扑，template 适配深浅色菜单栏）。
enum AppBrandIcon {
    private static let menuBarSize = NSSize(width: 18, height: 18)
    private static let runningImage: NSImage = makeMenuBarImage(alpha: 1)
    private static let stoppedImage: NSImage = makeMenuBarImage(alpha: 0.45)

    static func menuBarImage(isRunning: Bool) -> NSImage {
        isRunning ? runningImage : stoppedImage
    }

    private static func makeMenuBarImage(alpha: CGFloat) -> NSImage {
        let image = drawTopologyTemplate(size: menuBarSize, alpha: alpha)
        image.isTemplate = true
        return image
    }

    /// 与 generate_icon.swift 同源几何，缩放到菜单栏尺寸。template 图以 alpha 表达明暗。
    private static func drawTopologyTemplate(size: NSSize, alpha: CGFloat) -> NSImage {
        NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else {
                return false
            }
            let color = NSColor.black.withAlphaComponent(alpha).cgColor
            ctx.setFillColor(color)
            ctx.setStrokeColor(color)
            ctx.setLineCap(.round)

            let scale = size.width / 1024
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: x * scale, y: y * scale)
            }

            let center = point(512, 512)
            let nodes = [point(300, 710), point(724, 710), point(300, 314), point(724, 314)]
            let lineWidth = max(1.1, 38 * scale)
            let nodeR = max(1.8, 66 * scale)

            for node in nodes {
                ctx.setLineWidth(lineWidth)
                ctx.move(to: center)
                ctx.addLine(to: node)
                ctx.strokePath()
                ctx.fillEllipse(in: CGRect(x: node.x - nodeR, y: node.y - nodeR, width: nodeR * 2, height: nodeR * 2))
            }

            let gw = CGRect(x: 374 * scale, y: 396 * scale, width: 276 * scale, height: 232 * scale)
            let path = CGPath(roundedRect: gw, cornerWidth: 58 * scale, cornerHeight: 58 * scale, transform: nil)
            ctx.addPath(path)
            ctx.fillPath()

            let dotR = max(0.6, 18 * scale)
            for x in [438.0, 512.0, 586.0] {
                let c = point(x, 498)
                ctx.fillEllipse(in: CGRect(x: c.x - dotR, y: c.y - dotR, width: dotR * 2, height: dotR * 2))
            }
            return true
        }
    }
}

/// 用 AppKit 状态栏替代 MenuBarExtra，避免系统把彩色图标替换成默认「地球」。
@MainActor
final class StatusBarController: NSObject, NSMenuDelegate {
    static let shared = StatusBarController()

    private var statusItem: NSStatusItem?
    private let statusMenu = NSMenu()
    private var model: AppModel?
    private var lastRenderedRunning: Bool?
    private var cancellables: Set<AnyCancellable> = []

    func install(model: AppModel) {
        self.model = model
        if statusItem == nil {
            statusMenu.delegate = self
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            item.button?.imagePosition = .imageOnly
            item.button?.toolTip = "LAN Proxy Gateway"
            item.menu = statusMenu
            statusItem = item
        }
        refreshIcon(isRunning: model.isRunning)

        cancellables.removeAll()
        model.$status
            .map { $0?.running == true }
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] isRunning in
                self?.refreshIcon(isRunning: isRunning)
            }
            .store(in: &cancellables)
    }

    private func refreshIcon(isRunning: Bool) {
        guard lastRenderedRunning != isRunning else { return }
        lastRenderedRunning = isRunning
        statusItem?.button?.image = AppBrandIcon.menuBarImage(isRunning: isRunning)
    }

    nonisolated func menuNeedsUpdate(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            populateMenu(menu)
        }
    }

    private func populateMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        if let model {
            let statusLine: String
            if model.isRunning {
                let ip = model.status?.gateway.localIP.nonEmpty ?? "--"
                statusLine = model.isProxyDown
                    ? "网关运行中（代理已降级直连） · \(ip)"
                    : "网关运行中 · \(ip)"
            } else {
                statusLine = "网关核心已停止"
            }
            let header = NSMenuItem(title: statusLine, action: nil, keyEquivalent: "")
            header.isEnabled = false
            menu.addItem(header)
            if model.isRunning {
                let proxyMS = model.stats?.health(for: "proxy")?.latencyMS
                let latencyText = (proxyMS != nil && proxyMS! > 0) ? "\(Int(proxyMS!.rounded())) ms" : "--"
                let detail = NSMenuItem(title: "活跃设备 \(model.activeDeviceCount) 台 · 代理延迟 \(latencyText)", action: nil, keyEquivalent: "")
                detail.isEnabled = false
                menu.addItem(detail)
            }
            menu.addItem(.separator())
        }
        menu.addItem(withTitle: "打开控制台", action: #selector(openConsole), keyEquivalent: "")
        menu.addItem(.separator())

        guard let model else {
            for item in menu.items { item.target = self }
            return
        }
        let localProxyTitle = model.isLocalSystemProxyEnabled
            ? "本机系统代理 (:\(model.localSystemProxyPortText))"
            : "开启本机系统代理 (:\(model.localSystemProxyPortText))"
        let localProxyItem = NSMenuItem(title: localProxyTitle, action: #selector(toggleLocalSystemProxy), keyEquivalent: "")
        localProxyItem.state = model.isLocalSystemProxyEnabled ? .on : .off
        localProxyItem.isEnabled = !model.isTogglingLocalSystemProxy && (model.isRunning || model.isLocalSystemProxyEnabled)
        menu.addItem(localProxyItem)
        menu.addItem(.separator())

        if model.isRunning {
            menu.addItem(withTitle: "重启核心服务", action: #selector(restartCore), keyEquivalent: "")
            menu.addItem(withTitle: "停止核心服务", action: #selector(stopCore), keyEquivalent: "")
        } else {
            let title = model.isConfigured ? "启动核心服务" : "初始化并启动"
            menu.addItem(withTitle: title, action: #selector(startCore), keyEquivalent: "")
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "退出", action: #selector(quit), keyEquivalent: "q")

        for item in menu.items {
            item.target = self
        }
    }

    @objc private func openConsole() {
        MainWindowCoordinator.shared.openMainWindow()
    }

    @objc private func toggleLocalSystemProxy() {
        guard let model else { return }
        let target = !model.isLocalSystemProxyEnabled
        Task { await model.setLocalSystemProxy(target) }
    }
    @objc private func restartCore() { model?.restart() }
    @objc private func stopCore() { model?.stop() }
    @objc private func startCore() { model?.initializeAndStart() }
    @objc private func quit() { NSApp.terminate(nil) }
}

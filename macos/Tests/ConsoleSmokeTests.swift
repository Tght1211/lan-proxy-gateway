import AppKit
import SwiftUI
@testable import LANProxyGatewayApp

/// Offscreen test of the native editor. Never start a core or submit a draft.
@main @MainActor
struct ConsoleSmokeTests {
    static func fields(_ view: NSView) -> [NSTextField] {
        if let field = view as? NSTextField { return [field] }
        return view.subviews.flatMap(fields)
    }

    static func main() throws {
        _ = NSApplication.shared
        let centers = ["rules": CGPoint(x: 100, y: 200), "proxy": CGPoint(x: 220, y: 80)]
        let outgoing = TopologyLink("rules", "proxy")
        let wire = TopologyWire(outgoing, positions: centers)!
        precondition(wire.point(0) == wire.start && wire.point(1) == wire.end)
        precondition(wire.start.x > centers["rules"]!.x && wire.end.x < centers["proxy"]!.x)
        precondition(wire.point(0.5).y == 140)
        precondition(TopologyWire(outgoing, positions: [:]) == nil)
        let fixture = """
        {"configured":true,"running":false,"egress":"direct","quic_block":false,
         "dns":{"enabled":true,"port":1053,"hijack":false,"fake_ip":true},
         "gateway":{"IPForward":true,"Interface":"en0","LocalIP":"192.0.2.10","Router":"192.0.2.1"},
         "ports":{"redir":17892,"api":19090,"dns":1053},"config_file":"fixture.yaml","log_file":"fixture.log",
         "routing":[{"type":"domain","value":"original.example","action":"direct","group":"Test"}]}
        """
        let status = try JSONDecoder().decode(GatewayStatus.self, from: Data(fixture.utf8))
        let model = AppModel(initialSnapshot: .init(status: status, stats: nil, issue: nil))
        model.themeID = "graphite"
        model.selectedSection = .rules
        let host = NSHostingView(rootView: ContentView().environmentObject(model).frame(width: 1080, height: 700))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 700),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        func settle() {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            host.layoutSubtreeIfNeeded()
        }
        settle()
        guard let field = fields(host).first(where: { $0.stringValue == "original.example" }) else {
            fatalError("Rule editor field unavailable")
        }
        field.stringValue = "draft.example"
        NotificationCenter.default.post(name: NSControl.textDidChangeNotification, object: field)
        settle()
        var visited: Set<AppSection> = [.rules]
        for section in [AppSection.overview, .connections] {
            model.navigate(to: ConsoleDestination.all.first { $0.section == section }!)
            settle()
            precondition(model.selectedSection == section)
            visited.insert(section)
        }
        for tab in ["upstreams", "learning", "devices", "gateway", "pac", "http", "wifi",
                    "features", "diagnostics", "agent", "general", "rules"] {
            let destination = ConsoleDestination.all.first { $0.tab == tab }!
            model.navigate(to: destination)
            if tab == "general" { model.themeID = "light" }
            settle()
            precondition(model.selectedSection == destination.section)
            visited.insert(destination.section)
            let current = [AppSection.rules: model.rulesTab, .devices: model.deviceTab, .settings: model.settingsCategory]
            precondition(current[destination.section] == tab)
        }
        precondition(visited == Set(AppSection.allCases))
        precondition(fields(host).contains { $0.stringValue == "draft.example" }, "Unsaved draft was lost")
        precondition(model.status?.routing == status.routing, "Navigation changed saved rules")
        let calls = try String(contentsOfFile: "gateway.calls", encoding: .utf8).split(separator: "\n")
        let reads: Set<Substring> = ["hotspot status", "service status"]
        print("Gateway calls", calls)
        precondition(!calls.isEmpty && Set(calls).isSubset(of: reads), "Unexpected gateway command")
        print("Console navigation, theme switching and draft retention passed")
    }
}

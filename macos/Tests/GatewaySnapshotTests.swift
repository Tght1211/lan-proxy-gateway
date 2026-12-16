import Foundation

private struct Reader: GatewayReading {
    var running: Bool? = true
    var runtime: String?
    enum Failure: Error { case offline }

    func status() async throws -> GatewayStatus {
        guard let running else { throw Failure.offline }
        let json = """
        {"configured":true,"running":\(running),"egress":"proxy","proxy_fail_action":"reject","dns":{"enabled":true,"port":1053,"hijack":false,"fake_ip":true},"quic_block":true,"gateway":{"IPForward":true,"Interface":"en0","LocalIP":"192.168.1.10","Router":"192.168.1.1"},"ports":{"redir":17892,"api":19090,"dns":1053},"config_file":"test.yaml","log_file":"test.log"}
        """
        return try JSONDecoder().decode(GatewayStatus.self, from: Data(json.utf8))
    }

    func stats(apiPort: Int, configFile: String) async throws -> RuntimeStats {
        precondition(running == true && apiPort == 19090 && configFile == "test.yaml")
        guard let runtime else { throw Failure.offline }
        let json = """
        {"egress":"direct","uptime_sec":12,"relay":{},"health":{"history":[{"at":100,"ok":true,"latency_ms":5}]},\(runtime)}
        """
        return try JSONDecoder().decode(RuntimeStats.self, from: Data(json.utf8))
    }
}

@main struct GatewaySnapshotTests {
    @MainActor static func main() async throws {
        let unavailable = await GatewaySnapshot.read(from: Reader(running: nil))
        let stopped = await GatewaySnapshot.read(from: Reader(running: false))
        let missing = await GatewaySnapshot.read(from: Reader())
        precondition(unavailable.issue == .status && unavailable.summary != stopped.summary)
        precondition(stopped.issue == nil && stopped.stats == nil)
        precondition(missing.issue == .telemetry && missing.status?.running == true)
        let legacy = await GatewaySnapshot.read(from: Reader(runtime: #""schema_version":2"#))
        precondition(legacy.issue == .incompatible(2) && legacy.policy == .reject)
        let now = Date(timeIntervalSinceReferenceDate: 100)
        precondition(legacy.stats?.recentProbe(for: "proxy", at: now) == nil)
        precondition(legacy.stats?.recentProbe(for: "direct", at: now)?.ok == true)
        precondition(legacy.stats?.recentProbe(for: "direct", at: now.addingTimeInterval(30)) == nil)
        for policy in [ProxyFailurePolicy.direct, .reject, .keepProxy, .unknown] {
            let next = await GatewaySnapshot.read(from: Reader(runtime: """
            "schema_version":3,"proxy_fail_action":"\(policy.rawValue)","egress_health":{"proxy_down":true},
            "components":[{"name":"relay","running":true,"crashes":2},{"name":"dns","running":false,"crashes":0}]
            """))
            precondition(next.issue == nil && next.policy == policy && next.summary.contains(policy.label))
            precondition(next.summary.contains("直连") == (policy == .direct))
            precondition(next.stoppedComponents.map(\.name) == ["dns"])
        }
        let queue = GatewayRefreshQueue()
        var reads = 0
        var release: CheckedContinuation<Void, Never>?
        func read() async {
            reads += 1
            if reads == 1 { await withCheckedContinuation { release = $0 } }
        }
        let first = Task { await queue.run { await read() } }
        while release == nil { await Task.yield() }
        await queue.run(periodic: true) { preconditionFailure("periodic overlap") }
        let second = Task { await queue.run { await read() }; precondition(reads == 2) }
        await Task.yield()
        release?.resume()
        await first.value
        await second.value
        precondition(reads == 2)

        let parsed = ClashNodeYAMLParser.parse("- {name: test, type: https, server: node.example, port: 443}")
        precondition(parsed?.tls == true && parsed?.type == "http")
        let input = NamedUpstreamDraft.newChain()
        precondition(input.via == "proxy" && input.tls && !input.skipCertVerify)
        print("Gateway snapshot, refresh, policy and upstream tests passed")
    }
}

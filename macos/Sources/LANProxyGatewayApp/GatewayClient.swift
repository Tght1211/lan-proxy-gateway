import Foundation

enum GatewayClientError: LocalizedError {
    case engineNotFound
    case commandFailed(String)
    case invalidOutput(String)

    var errorDescription: String? {
        switch self {
        case .engineNotFound:
            return "App 中没有找到 gateway 核心程序，请重新安装。"
        case .commandFailed(let message):
            return message
        case .invalidOutput(let message):
            return "无法解析 gateway 返回的数据：\(message)"
        }
    }
}

struct GatewayClient {
    private static let loopbackSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config)
    }()

    var bundledEngineURL: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("gateway")
    }

    private var engineURL: URL? {
        if let bundledEngineURL,
           FileManager.default.isExecutableFile(atPath: bundledEngineURL.path) {
            return bundledEngineURL
        }
        let developmentCandidates = [
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent("gateway"),
            URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .deletingLastPathComponent().appendingPathComponent("gateway"),
            URL(fileURLWithPath: "/usr/local/bin/gateway"),
            URL(fileURLWithPath: "/opt/homebrew/bin/gateway")
        ]
        return developmentCandidates.first {
            FileManager.default.isExecutableFile(atPath: $0.path)
        }
    }

    func hotspotStatus() async throws -> HotspotStatus {
        let data = try await run(arguments: ["hotspot", "status"], privileged: false).data
        return try JSONDecoder().decode(HotspotStatus.self, from: data)
    }

    func configureHotspot(_ action: String) async throws -> String {
        _ = try await output(arguments: ["hotspot", action], privileged: false)
        let service = try await serviceStatus()
        if service == "运行中" || service == "已加载" {
            return try await restartInstalledCore()
        }
        return try await restart()
    }

    // Keep launchd's existing environment/config location and executable path.
    // Restarting a detached copy lets KeepAlive immediately relaunch the old core.
    private func restartInstalledCore() async throws -> String {
        guard let source = engineURL else { throw GatewayClientError.engineNotFound }
        let plistURL = URL(fileURLWithPath: "/Library/LaunchDaemons/com.lan-proxy-gateway.plist")
        let data = try Data(contentsOf: plistURL)
        let plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        let args = plist?["ProgramArguments"] as? [String]
        guard args?.first == "/usr/local/bin/gateway" else {
            throw GatewayClientError.commandFailed("开机自启使用了自定义核心路径，请先更新该核心，再重新开启接管。")
        }
        let installed = "/usr/local/bin/gateway"
        let staged = "/usr/local/bin/.gateway-update-\(UUID().uuidString)"
        let command = [
            "trap \(shellQuote("/bin/rm -f " + shellQuote(staged))) EXIT",
            "/bin/cp \(shellQuote(source.path)) \(shellQuote(staged))",
            "/bin/chmod 755 \(shellQuote(staged))",
            "/bin/mv -f \(shellQuote(staged)) \(shellQuote(installed))",
            "(/usr/bin/env \(privilegedEnvironment()) \(shellQuote(installed)) stop >/dev/null 2>&1 || true)",
            "(/bin/launchctl enable system/com.lan-proxy-gateway >/dev/null 2>&1 || true)",
            "/bin/launchctl kickstart -k system/com.lan-proxy-gateway",
            "/bin/sleep 1"
        ].joined(separator: " && ")
        return try await runPrivilegedShell(command).text
    }

    func status() async throws -> GatewayStatus {
        let data = try await run(arguments: ["status", "--json"], privileged: false).data
        let decoder = JSONDecoder()
        do {
            return try decoder.decode(GatewayStatus.self, from: data)
        } catch {
            throw GatewayClientError.invalidOutput(error.localizedDescription)
        }
    }

    func stats(apiPort: Int, configFile: String) async throws -> RuntimeStats {
        let url = URL(string: "http://127.0.0.1:\(apiPort)/api/stats")!
        var request = URLRequest(url: url)
        let tokenURL = URL(fileURLWithPath: configFile).deletingLastPathComponent().appendingPathComponent("api-token")
        let token = try String(contentsOf: tokenURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 2
        let (data, response) = try await Self.loopbackSession.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw GatewayClientError.commandFailed("核心服务状态接口暂时不可用。")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(RuntimeStats.self, from: data)
    }

    func initialize() async throws -> String {
        try await output(arguments: ["init"], privileged: false)
    }

    func start() async throws -> String {
        try await output(arguments: ["start"], privileged: true)
    }

    func stop() async throws -> String {
        try await output(arguments: ["stop"], privileged: true)
    }

    func restart() async throws -> String {
        let service = try await serviceStatus()
        if service == "运行中" || service == "已加载" {
            return try await restartInstalledCore()
        }
        return try await output(arguments: ["restart"], privileged: true)
    }

    func setProxy(type: String, host: String, port: Int) async throws -> String {
        try await output(
            arguments: ["egress", "proxy", "--type", type, "--host", host, "--port", String(port)],
            privileged: false
        )
    }

    func testProxy(type: String, host: String, port: Int) async throws -> String {
        try await output(
            arguments: ["system-proxy", "test", "--type", type, "--host", host, "--port", String(port)],
            privileged: false
        )
    }

    func setDirect() async throws -> String {
        try await output(arguments: ["egress", "direct"], privileged: false)
    }

    func setProxyFailAction(_ action: String) async throws -> String {
        try await output(arguments: ["egress", "fail-action", "--action", action], privileged: false)
    }

    func setUpstreams(_ upstreams: [NamedUpstreamInput]) async throws -> String {
        let data = try JSONEncoder().encode(upstreams)
        guard let json = String(data: data, encoding: .utf8) else {
            throw GatewayClientError.invalidOutput("无法编码扩展出口节点")
        }
        return try await output(arguments: ["egress", "upstreams", "set", "--upstreams-json", json], privileged: false)
    }

    func setUpstreamGroups(_ groups: [UpstreamGroupInput]) async throws -> String {
        let data = try JSONEncoder().encode(groups)
        guard let json = String(data: data, encoding: .utf8) else {
            throw GatewayClientError.invalidOutput("无法编码链式节点组")
        }
        return try await output(arguments: ["egress", "groups", "set", "--groups-json", json], privileged: false)
    }

    func selectUpstreamGroupActive(group: String, member: String) async throws -> String {
        try await output(arguments: ["egress", "groups", "select", group, member], privileged: false)
    }

    func setUpstreamGroupEnabled(group: String, enabled: Bool) async throws -> String {
        try await output(arguments: ["egress", "groups", enabled ? "enable" : "disable", group], privileged: false)
    }

    func switchRoutingRules(from: String, to: String) async throws -> RuleMigrationResult {
        let data = try await run(
            arguments: ["routing", "switch", "--from", from, "--to", to, "--json"],
            privileged: false
        ).data
        return try JSONDecoder().decode(RuleMigrationResult.self, from: data)
    }

    func copyRoutingRules(from: String, to: String, group: String? = nil) async throws -> RuleMigrationResult {
        var args = ["routing", "copy", "--from", from, "--to", to, "--json"]
        if let group, !group.isEmpty {
            args += ["--group", group]
        }
        let data = try await run(arguments: args, privileged: false).data
        return try JSONDecoder().decode(RuleMigrationResult.self, from: data)
    }

    func testUpstream(_ upstream: NamedUpstreamInput) async throws -> UpstreamTestResult {
        let data = try JSONEncoder().encode(upstream)
        guard let json = String(data: data, encoding: .utf8) else {
            throw GatewayClientError.invalidOutput("无法编码测试节点")
        }
        let resultData = try await run(arguments: ["egress", "upstreams", "test", "--upstream-json", json], privileged: false).data
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(UpstreamTestResult.self, from: resultData)
    }

    func learningAction(_ action: String, host: String) async throws -> String {
        try await output(arguments: ["learning", action, host], privileged: false)
    }

    func setRoutingRules(_ rules: [RoutingRule], expected: [RoutingRule]) async throws -> String {
        guard let engineURL else { throw GatewayClientError.engineNotFound }
        let encoder = JSONEncoder()
        let input = try encoder.encode(["rules": rules, "expected": expected])
        // Development builds may use an older external CLI. Keep its flags
        // for small edits. Never drop the baseline to fit an argument limit.
        if engineURL != bundledEngineURL && input.count < 128 * 1024 {
            let arguments = ["routing", "set",
                             "--rules-json", String(decoding: try encoder.encode(rules), as: UTF8.self),
                             "--expected-rules-json", String(decoding: try encoder.encode(expected), as: UTF8.self)]
            return try await runProcess(executable: engineURL, arguments: arguments).text
        }
        return try await runProcess(executable: engineURL, arguments: ["routing", "set", "--stdin"], input: input).text
    }

    func setConnectionRoutingRule(_ shortcut: ConnectionRoutingShortcut, action: ConnectionRouteAction) async throws -> String {
        try await shortcut.save(action: action, readRules: {
            guard let rules = try await self.status().routing else { throw ConnectionRoutingError.unavailable }
            return rules
        }, writeRules: { rules, baseline in
            _ = try await self.setRoutingRules(rules, expected: baseline)
        })
        return "已保存精确域名规则"
    }

    func setLANHTTPProxy(enabled: Bool, port: Int, auth: String, username: String, password: String?, authBypassIPs: [String]) async throws -> String {
        guard let engineURL else { throw GatewayClientError.engineNotFound }
        var config: [String: Any] = ["enabled": enabled, "port": port, "auth": auth, "username": username, "auth_bypass_ips": authBypassIPs]
        if let password { config["password"] = password }
        let input = try JSONSerialization.data(withJSONObject: config)
        return try await runProcess(executable: engineURL, arguments: ["http-proxy", "set"], input: input).text
    }

    func installService() async throws -> String {
        guard let source = bundledEngineURL ?? engineURL else {
            throw GatewayClientError.engineNotFound
        }
        let installed = "/usr/local/bin/gateway"
        let command = [
            "/bin/mkdir -p /usr/local/bin",
            "/bin/cp \(shellQuote(source.path)) \(shellQuote(installed))",
            "/bin/chmod 755 \(shellQuote(installed))",
            "/usr/bin/env \(privilegedEnvironment()) \(shellQuote(installed)) service install"
        ].joined(separator: " && ")
        return try await runPrivilegedShell(command).text
    }

    func uninstallService() async throws -> String {
        try await output(arguments: ["service", "uninstall"], privileged: true)
    }

    func readLog(path: String) async -> String {
        await Task.detached {
            guard let handle = FileHandle(forReadingAtPath: path) else { return "" }
            defer { try? handle.close() }
            do {
                let end = try handle.seekToEnd()
                try handle.seek(toOffset: end > 262_144 ? end - 262_144 : 0)
                let data = try handle.readToEnd() ?? Data()
                return String(decoding: data, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).suffix(500).joined(separator: "\n")
            } catch { return "读取日志失败：\(error.localizedDescription)" }
        }.value
    }

    func exportAgentSkill(to destination: URL) async throws -> String {
        try await output(arguments: ["skill", "export", "--output", destination.path, "--force"], privileged: false)
    }

    func serviceStatus() async throws -> String {
        try await output(arguments: ["service", "status"], privileged: false)
    }

    func updateBundledCore(restart: Bool) async throws -> String {
        if restart {
            let service = try await serviceStatus()
            if service == "运行中" || service == "已加载" { return try await restartInstalledCore() }
        }
        return try await installCLI(restart: restart)
    }

    func installCLI(restart: Bool = false) async throws -> String {
        guard let source = bundledEngineURL,
              FileManager.default.isExecutableFile(atPath: source.path) else {
            throw GatewayClientError.engineNotFound
        }
        var commands = [
            "/bin/mkdir -p /usr/local/bin",
            "/bin/cp \(shellQuote(source.path)) /usr/local/bin/gateway",
            "/bin/chmod 755 /usr/local/bin/gateway"
        ]
        if restart { commands.append("/usr/bin/env \(privilegedEnvironment()) /usr/local/bin/gateway restart") }
        return try await runPrivilegedShell(commands.joined(separator: " && ")).text
    }

    func natDiag(apiPort: Int, configFile: String) async throws -> NATDiagResult {
        let url = URL(string: "http://127.0.0.1:\(apiPort)/api/nat-diag")!
        var request = URLRequest(url: url)
        let tokenURL = URL(fileURLWithPath: configFile).deletingLastPathComponent().appendingPathComponent("api-token")
        let token = try String(contentsOf: tokenURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.timeoutInterval = 10
        let (data, response) = try await Self.loopbackSession.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw GatewayClientError.commandFailed("NAT 诊断接口暂时不可用。")
        }
        return try JSONDecoder().decode(NATDiagResult.self, from: data)
    }

    func setLocalSystemProxy(enabled: Bool? = nil, guardEnabled: Bool? = nil, apiPort: Int, configFile: String) async throws -> LocalSystemProxyStatus {
        let url = URL(string: "http://127.0.0.1:\(apiPort)/api/local-proxy")!
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        let tokenURL = URL(fileURLWithPath: configFile).deletingLastPathComponent().appendingPathComponent("api-token")
        let token = try String(contentsOf: tokenURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var payload: [String: Bool] = [:]
        if let enabled { payload["enabled"] = enabled }
        if let guardEnabled { payload["guard"] = guardEnabled }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        request.timeoutInterval = 10
        let (data, response) = try await Self.loopbackSession.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GatewayClientError.commandFailed("核心服务接口无响应。")
        }
        if http.statusCode == 404 {
            throw GatewayClientError.commandFailed("当前运行中的核心版本较旧，不支持一键本机系统代理；请先点击「重启」更新核心后再试。")
        }
        guard http.statusCode == 200 else {
            let msg = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw GatewayClientError.commandFailed(msg.isEmpty ? "切换本机系统代理失败（HTTP \(http.statusCode)）。" : msg)
        }
        return try JSONDecoder().decode(LocalSystemProxyStatus.self, from: data)
    }

    func setLocalSystemProxyGuardFallback(_ enabled: Bool) async throws -> String {
        try await output(arguments: ["local-proxy", "guard", enabled ? "on" : "off"], privileged: false)
    }

    func disableLocalSystemProxyFallback() async throws -> String {
        try await output(arguments: ["local-proxy", "off"], privileged: true)
    }

    private func output(arguments: [String], privileged: Bool) async throws -> String {
        try await run(arguments: arguments, privileged: privileged).text
    }

    private func run(arguments: [String], privileged: Bool) async throws -> CommandResult {
        guard let engineURL else { throw GatewayClientError.engineNotFound }
        if privileged {
            let args = arguments.map(shellQuote).joined(separator: " ")
            return try await runPrivilegedShell(
                "/usr/bin/env \(privilegedEnvironment()) \(shellQuote(engineURL.path)) \(args)"
            )
        }
        return try await runProcess(executable: engineURL, arguments: arguments)
    }

    func runPrivilegedShell(_ command: String) async throws -> CommandResult {
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return try await runProcess(
            executable: URL(fileURLWithPath: "/usr/bin/osascript"),
            arguments: ["-e", "do shell script \"\(escaped)\" with administrator privileges"]
        )
    }

    func runProcess(executable: URL, arguments: [String], input: Data? = nil) async throws -> CommandResult {
        try await Task.detached {
            let process = Process()
            let stdin = Pipe()
            if input != nil { process.standardInput = stdin }
            let stdout = Pipe()
            let stderr = Pipe()
            process.executableURL = executable
            process.arguments = arguments
            process.standardOutput = stdout
            process.standardError = stderr
            do {
                try process.run()
            } catch {
                throw GatewayClientError.commandFailed(error.localizedDescription)
            }
            if let input {
                try stdin.fileHandleForWriting.write(contentsOf: input)
                try stdin.fileHandleForWriting.close()
            }
            async let out = stdout.fileHandleForReading.readToEnd() ?? Data()
            async let err = stderr.fileHandleForReading.readToEnd() ?? Data()
            process.waitUntilExit()
            let (outputData, errorData) = try await (out, err)
            guard process.terminationStatus == 0 else {
                let message = String(decoding: errorData.isEmpty ? outputData : errorData, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                throw GatewayClientError.commandFailed(message.isEmpty ? "\(executable.lastPathComponent) 执行失败（退出码 \(process.terminationStatus)）。" : message)
            }
            return CommandResult(data: outputData)
        }.value
    }

    private func privilegedEnvironment() -> String {
        userIdentityEnvironment().map { "\($0.key)=\(shellQuote($0.value))" }
            .sorted().joined(separator: " ")
    }

    private func userIdentityEnvironment() -> [String: String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let username = NSUserName()
        return [
            "HOME": home,
            "SUDO_USER": username,
            "SUDO_UID": String(getuid()),
            "SUDO_GID": String(getgid())
        ]
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

struct CommandResult {
    let data: Data
    var text: String {
        String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

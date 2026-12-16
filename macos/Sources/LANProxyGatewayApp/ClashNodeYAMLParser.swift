import Foundation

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

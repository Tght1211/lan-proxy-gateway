import Foundation

struct ClashSubscriptionLinks: Equatable {
    let localURL: String
    let lanURL: String?
    let loopbackBypassed: Bool
    let authEnabled: Bool
    let credentialsEmbeddedInLAN: Bool
    let credentialsEmbeddedInLocal: Bool

    static func build(
        httpProxy: LANHTTPProxyStatus,
        lanAddress: String?,
        password: String?
    ) -> ClashSubscriptionLinks {
        let authEnabled = httpProxy.auth == "basic"
        let username = httpProxy.username.trimmingCharacters(in: .whitespacesAndNewlines)
        let bypassSet = Set((httpProxy.authBypassIPs ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        let loopbackBypassed = !authEnabled || bypassSet.contains("127.0.0.1")

        let hasCompleteCreds = authEnabled && !username.isEmpty && (password?.isEmpty == false)
        let needLocalCreds = authEnabled && !loopbackBypassed

        let localURL: String
        let embeddedLocal: Bool
        if needLocalCreds && hasCompleteCreds, let password {
            localURL = makeURL(host: "127.0.0.1", port: httpProxy.port, username: username, password: password)
            embeddedLocal = true
        } else {
            localURL = makeURL(host: "127.0.0.1", port: httpProxy.port, username: nil, password: nil)
            embeddedLocal = false
        }

        let trimmedLAN = lanAddress?.trimmingCharacters(in: .whitespacesAndNewlines)
        let validLAN: String? = {
            guard let v = trimmedLAN, !v.isEmpty, v != "—" else { return nil }
            return v
        }()

        let lanURL: String?
        let embeddedLAN: Bool
        if let host = validLAN {
            if authEnabled && hasCompleteCreds, let password {
                lanURL = makeURL(host: host, port: httpProxy.port, username: username, password: password)
                embeddedLAN = true
            } else {
                lanURL = makeURL(host: host, port: httpProxy.port, username: nil, password: nil)
                embeddedLAN = false
            }
        } else {
            lanURL = nil
            embeddedLAN = false
        }

        return ClashSubscriptionLinks(
            localURL: localURL,
            lanURL: lanURL,
            loopbackBypassed: loopbackBypassed,
            authEnabled: authEnabled,
            credentialsEmbeddedInLAN: embeddedLAN,
            credentialsEmbeddedInLocal: embeddedLocal
        )
    }

    private static let userInfoAllowed: CharacterSet = {
        var allowed = CharacterSet.urlUserAllowed
        allowed.remove(charactersIn: ":@/?#[]%")
        return allowed
    }()

    private static func makeURL(host: String, port: Int, username: String?, password: String?) -> String {
        var components = URLComponents()
        components.scheme = "http"
        components.host = host
        components.port = port
        components.path = "/clash.yaml"
        if let username, !username.isEmpty {
            components.percentEncodedUser = username.addingPercentEncoding(withAllowedCharacters: userInfoAllowed) ?? username
            if let password {
                components.percentEncodedPassword = password.addingPercentEncoding(withAllowedCharacters: userInfoAllowed) ?? password
            }
        }
        if let rendered = components.string {
            return rendered
        }
        let formattedHost = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return "http://\(formattedHost):\(port)/clash.yaml"
    }
}

enum LocalHTTPProxyCredentialReader {
    /// Reads `http_proxy.password` from the local user's private `gateway.yaml` (mode 0600).
    /// Returns nil if the file is absent, unreadable, or does not define a password.
    static func readPassword(fromConfigFile path: String) -> String? {
        guard !path.isEmpty,
              let content = try? String(contentsOfFile: path, encoding: .utf8) else {
            return nil
        }
        return parsePassword(fromYAML: content)
    }

    static func parsePassword(fromYAML yaml: String) -> String? {
        var inHTTPProxy = false
        var blockIndent: Int?

        for rawLine in yaml.components(separatedBy: .newlines) {
            let line = rawLine.hasSuffix("\r") ? String(rawLine.dropLast()) : rawLine
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let indent = line.prefix { $0 == " " || $0 == "\t" }.count
            if indent == 0 {
                if trimmed == "http_proxy:" || trimmed.hasPrefix("http_proxy:") {
                    inHTTPProxy = true
                    blockIndent = nil
                } else if inHTTPProxy {
                    break
                }
                continue
            }

            guard inHTTPProxy else { continue }
            if blockIndent == nil {
                blockIndent = indent
            }
            // Only match direct children of http_proxy, not deeper nested sections.
            guard indent == blockIndent else { continue }

            guard let colonIndex = trimmed.firstIndex(of: ":") else { continue }
            let key = trimmed[..<colonIndex].trimmingCharacters(in: .whitespaces)
            guard key == "password" else { continue }

            let rawValue = String(trimmed[trimmed.index(after: colonIndex)...])
                .trimmingCharacters(in: .whitespaces)
            return decodeYAMLScalar(rawValue)
        }
        return nil
    }

    private static func decodeYAMLScalar(_ raw: String) -> String? {
        if raw.isEmpty || raw == "null" || raw == "~" {
            return nil
        }
        if raw.hasPrefix("'") {
            // YAML single-quoted string: '' escapes a literal '
            let chars = Array(raw.dropFirst())
            var out = ""
            var i = 0
            while i < chars.count {
                if chars[i] == "'" {
                    if i + 1 < chars.count && chars[i + 1] == "'" {
                        out.append("'")
                        i += 2
                        continue
                    }
                    return out.isEmpty ? nil : out
                }
                out.append(chars[i])
                i += 1
            }
            return out.isEmpty ? nil : out
        }
        if raw.hasPrefix("\"") {
            let chars = Array(raw.dropFirst())
            var out = ""
            var i = 0
            while i < chars.count {
                let ch = chars[i]
                if ch == "\"" {
                    return out.isEmpty ? nil : out
                }
                if ch == "\\" && i + 1 < chars.count {
                    let next = chars[i + 1]
                    switch next {
                    case "\\": out.append("\\"); i += 2
                    case "\"": out.append("\""); i += 2
                    case "/": out.append("/"); i += 2
                    case "n": out.append("\n"); i += 2
                    case "r": out.append("\r"); i += 2
                    case "t": out.append("\t"); i += 2
                    case "b": out.append("\u{08}"); i += 2
                    case "f": out.append("\u{0C}"); i += 2
                    case "0": out.append("\0"); i += 2
                    case "x":
                        if let scalar = parseHexScalar(chars, start: i + 2, length: 2) {
                            out.append(Character(scalar))
                            i += 4
                        } else {
                            out.append(next); i += 2
                        }
                    case "u":
                        if let scalar = parseHexScalar(chars, start: i + 2, length: 4) {
                            out.append(Character(scalar))
                            i += 6
                        } else {
                            out.append(next); i += 2
                        }
                    case "U":
                        if let scalar = parseHexScalar(chars, start: i + 2, length: 8) {
                            out.append(Character(scalar))
                            i += 10
                        } else {
                            out.append(next); i += 2
                        }
                    default:
                        out.append(next); i += 2
                    }
                    continue
                }
                out.append(ch)
                i += 1
            }
            return out.isEmpty ? nil : out
        }

        // Plain unquoted scalar: strip trailing inline comment (` #...` or `\t#...`)
        var value = raw
        if let idx = value.range(of: " #") ?? value.range(of: "\t#") {
            value = String(value[..<idx.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        return value.isEmpty ? nil : value
    }

    private static func parseHexScalar(_ chars: [Character], start: Int, length: Int) -> UnicodeScalar? {
        guard start + length <= chars.count else { return nil }
        let hex = String(chars[start..<(start + length)])
        guard let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) else { return nil }
        return scalar
    }
}

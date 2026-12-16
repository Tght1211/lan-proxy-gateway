import Foundation

// MARK: - Group Draft

struct UpstreamGroupDraft: Identifiable {
    let id = UUID()
    let originalName: String?
    var name: String
    var enabled: Bool
    var members: [String]
    var active: String
    var migrateExistingRules: Bool

    static func newGroup(from upstreams: [NamedUpstreamStatus], preferredActive: String? = nil) -> UpstreamGroupDraft {
        let allNames = upstreams.map(\.name)
        let active = preferredActive ?? allNames.first ?? ""
        return UpstreamGroupDraft(
            originalName: nil,
            name: "ai",
            enabled: true,
            members: allNames,
            active: active,
            migrateExistingRules: true
        )
    }

    init(originalName: String?, name: String, enabled: Bool, members: [String], active: String, migrateExistingRules: Bool) {
        self.originalName = originalName
        self.name = name
        self.enabled = enabled
        self.members = members
        self.active = active
        self.migrateExistingRules = migrateExistingRules
    }

    init(from status: UpstreamGroupStatus) {
        self.originalName = status.name
        self.name = status.name
        self.enabled = status.enabled
        self.members = status.members
        self.active = status.active ?? status.members.first ?? ""
        self.migrateExistingRules = false
    }
}

// MARK: - Node Draft

struct NamedUpstreamDraft: Identifiable {
    let id = UUID()
    let originalName: String?
    var name: String
    var type: String
    var host: String
    var port: String
    var username: String
    var password: String
    var passwordSet: Bool
    var tls: Bool
    var skipCertVerify: Bool
    var via: String

    static func newChain() -> NamedUpstreamDraft {
        NamedUpstreamDraft(
            originalName: nil,
            name: "",
            type: "http",
            host: "",
            port: "4443",
            username: "",
            password: "",
            passwordSet: false,
            tls: true,
            skipCertVerify: false,
            via: "proxy"
        )
    }

    init(originalName: String?, name: String, type: String, host: String, port: String, username: String, password: String, passwordSet: Bool, tls: Bool, skipCertVerify: Bool, via: String) {
        self.originalName = originalName
        self.name = name
        self.type = type
        self.host = host
        self.port = port
        self.username = username
        self.password = password
        self.passwordSet = passwordSet
        self.tls = tls
        self.skipCertVerify = skipCertVerify
        self.via = via
    }

    init(from status: NamedUpstreamStatus) {
        self.originalName = status.name
        self.name = status.name
        self.type = status.type
        self.host = status.host
        self.port = String(status.port)
        self.username = status.username ?? ""
        self.password = ""
        self.passwordSet = status.passwordSet
        self.tls = status.tls
        self.skipCertVerify = status.skipCertVerify
        self.via = status.via
    }
}

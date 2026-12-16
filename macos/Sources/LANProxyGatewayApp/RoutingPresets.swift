import Foundation

struct RuleGroupPreset: Identifiable {
    let name: String
    let rules: [RoutingRule]
    var id: String { name }

    // This catalog is opt-in. Do not feed it to config.Default() or auto-learning.
    static let optional: [RuleGroupPreset] = [
        service("GitHub", ["github.com", "githubusercontent.com", "githubassets.com"]),
        service("Docker", ["docker.com", "docker.io"]),
        service("Cline / Codeium", ["cline.bot", "codeium.com"]),
        service("Grok", ["grok.com", "x.ai"]),
        service("Gmail", ["gmail.com", "googlemail.com"]),
        service("Steam", ["steampowered.com", "steamcommunity.com", "steamstatic.com"]),
        service("PlayStation", ["playstation.com", "playstation.net", "gaikai.com"]),
        service("Nintendo", ["nintendo.com", "nintendo.net"]),
        service("Spotify", ["spotify.com", "spotifycdn.com", "scdn.co"]),
        service("Apple 媒体服务", ["atve.tv.apple.com", "cma2.itunes.apple.com"], type: "domain"),
        service("Reddit", ["reddit.com", "redd.it"]),
        service("Instagram / Facebook", ["instagram.com", "cdninstagram.com", "facebook.com", "facebook.net", "fbcdn.net"]),
        service("X / Twitter", ["x.com", "twitter.com", "twimg.com", "t.co"])
    ]

    private static func service(_ name: String, _ domains: [String], type: String = "domain-suffix") -> Self {
        RuleGroupPreset(name: name, rules: domains.map {
            RoutingRule(type: type, value: $0, action: "proxy", group: name)
        })
    }
}

/// Mirrors first-match priority for identical selectors and domain suffixes.
/// CIDR containment and runtime DNS/egress decisions are outside this check.
struct RoutingCoverage {
    struct Entry: Identifiable {
        let number: Int
        let rule: RoutingRule
        var id: UUID { rule.id }
    }
    struct Overlap: Identifiable {
        let first: Entry
        let later: Entry
        var id: UUID { later.id }
        var differentExit: Bool { first.rule.action != later.rule.action }
    }
    private struct Key: Hashable {
        let type: String
        let value: String
        init(_ type: String, _ value: String) {
            self.type = type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self.value = value.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        }
    }
    private var first: [Key: Entry] = [:]
    private(set) var overlaps: [Overlap] = []
    private(set) var count = 0

    init(_ rules: [RoutingRule]) {
        for rule in rules {
            let entry = Entry(number: count + 1, rule: rule)
            if let earlier = covering(rule) {
                overlaps.append(Overlap(first: earlier, later: entry))
            }
            record(rule)
        }
    }

    private mutating func record(_ rule: RoutingRule) {
        count += 1
        let key = Key(rule.type, rule.value)
        if !key.value.isEmpty, first[key] == nil { first[key] = Entry(number: count, rule: rule) }
    }

    func covering(_ rule: RoutingRule) -> Entry? {
        let key = Key(rule.type, rule.value)
        var match = first[key]
        guard key.type == "domain" || key.type == "domain-suffix" else { return match }
        var suffix = key.value[...]
        while !suffix.isEmpty {
            if let candidate = first[Key("domain-suffix", String(suffix))],
               candidate.number < (match?.number ?? Int.max) { match = candidate }
            guard let dot = suffix.firstIndex(of: ".") else { break }
            suffix = suffix[suffix.index(after: dot)...]
        }
        return match
    }

    struct Preview: Identifiable {
        let rule: RoutingRule
        let prior: Entry?
        var id: UUID { rule.id }
    }

    func preview(_ template: [RoutingRule]) -> [Preview] {
        var combined = self
        return template.map { rule in
            let prior = combined.covering(rule)
            if prior == nil { combined.record(rule) }
            return Preview(rule: rule, prior: prior)
        }
    }
}

enum RoutingPresetInsertion {
    static func rules(_ template: [RoutingRule], excluding existing: [RoutingRule]) -> [RoutingRule] {
        RoutingCoverage(existing).preview(template).compactMap { item in
            guard item.prior == nil else { return nil }
            var copy = item.rule
            copy.id = UUID()
            return copy
        }
    }
}

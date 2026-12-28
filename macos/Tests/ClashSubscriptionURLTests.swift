import Foundation

@main struct ClashSubscriptionURLTests {
    static func main() {
        // 1. Dynamic username & password with loopback bypass enabled
        let basicBypassed = LANHTTPProxyStatus(
            enabled: true,
            port: 17890,
            auth: "basic",
            username: "alice",
            passwordSet: true,
            authBypassIPs: ["127.0.0.1"]
        )
        let links1 = ClashSubscriptionLinks.build(
            httpProxy: basicBypassed,
            lanAddress: "192.168.12.125",
            password: "my-secret"
        )
        precondition(links1.localURL == "http://127.0.0.1:17890/clash.yaml")
        precondition(links1.lanURL == "http://alice:my-secret@192.168.12.125:17890/clash.yaml")
        precondition(links1.loopbackBypassed && links1.authEnabled && links1.credentialsEmbeddedInLAN && !links1.credentialsEmbeddedInLocal)

        // 2. Different username & special characters in password (must percent-encode userinfo cleanly)
        let basicNoBypass = LANHTTPProxyStatus(
            enabled: true,
            port: 17894,
            auth: "basic",
            username: "bob",
            passwordSet: true,
            authBypassIPs: []
        )
        let links2 = ClashSubscriptionLinks.build(
            httpProxy: basicNoBypass,
            lanAddress: "192.168.1.10",
            password: "p@ss:w/rd#1"
        )
        precondition(links2.localURL == "http://bob:p%40ss%3Aw%2Frd%231@127.0.0.1:17894/clash.yaml", "got \(links2.localURL)")
        precondition(links2.lanURL == "http://bob:p%40ss%3Aw%2Frd%231@192.168.1.10:17894/clash.yaml", "got \(links2.lanURL ?? "nil")")
        precondition(!links2.loopbackBypassed && links2.credentialsEmbeddedInLAN && links2.credentialsEmbeddedInLocal)

        // 3. No auth -> neither URL embeds credentials
        let noAuth = LANHTTPProxyStatus(
            enabled: true,
            port: 17890,
            auth: "none",
            username: "",
            passwordSet: false,
            authBypassIPs: nil
        )
        let links3 = ClashSubscriptionLinks.build(
            httpProxy: noAuth,
            lanAddress: "192.168.12.125",
            password: "ignored"
        )
        precondition(links3.localURL == "http://127.0.0.1:17890/clash.yaml")
        precondition(links3.lanURL == "http://192.168.12.125:17890/clash.yaml")
        precondition(!links3.authEnabled && !links3.credentialsEmbeddedInLAN)

        // 4. YAML parser ignores egress.proxy.password and reads http_proxy.password in plain/single/double quotes
        let yamlPlain = """
        egress:
          proxy:
            username: upstream
            password: wrong-password
        http_proxy:
          enabled: true
          port: 17890
          auth: basic
          username: alice
          password: plain-pass # inline comment
        dns:
          enabled: true
        """
        precondition(LocalHTTPProxyCredentialReader.parsePassword(fromYAML: yamlPlain) == "plain-pass")

        let yamlSingle = """
        http_proxy:
          enabled: true
          password: 'it''s#secret'
        """
        precondition(LocalHTTPProxyCredentialReader.parsePassword(fromYAML: yamlSingle) == "it's#secret")

        let yamlDouble = """
        http_proxy:
          enabled: true
          password: "p\\"a\\\\s:1"
        """
        precondition(LocalHTTPProxyCredentialReader.parsePassword(fromYAML: yamlDouble) == #"p"a\s:1"#)

        let yamlNoHTTPProxyPassword = """
        egress:
          proxy:
            password: only-egress-password
        http_proxy:
          enabled: true
          auth: none
        """
        precondition(LocalHTTPProxyCredentialReader.parsePassword(fromYAML: yamlNoHTTPProxyPassword) == nil)

        print("Clash subscription URL & credential reader tests passed")
    }
}

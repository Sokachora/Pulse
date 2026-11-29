import Foundation
import Testing
@testable import Pulse

@Suite("Proxy manager")
struct ProxyManagerTests {
    @Test func parsesServiceListWithDisabledFlag() {
        let output = """
        An asterisk (*) denotes that a network service is disabled.
        Ethernet
        *Wi-Fi
        """
        let services = ProxyManager.parseServices(output)
        #expect(services.map(\.name) == ["Ethernet", "Wi-Fi"])
        #expect(services[0].isDisabled == false)
        #expect(services[1].isDisabled == true)
        #expect(services[1].displayName == "（已停用）Wi-Fi")
    }

    @Test func ignoresNetworksetupErrorLines() {
        let services = ProxyManager.parseServices("""
        ** Error: The parameters were not valid.
        Ethernet
        """)
        #expect(services.map(\.name) == ["Ethernet"])
    }

    @Test func parsesProxyOutput() {
        let values = ProxyManager.parseProxyValues("""
        Enabled: Yes
        Server: 127.0.0.1
        Port: 7890
        Authenticated Proxy Enabled: 0
        """)
        #expect(values?.enabled == true)
        #expect(values?.server == "127.0.0.1")
        #expect(values?.port == 7890)

        #expect(ProxyManager.parseProxyValues("nothing here") == nil)
    }

    @Test func parsesPacAndAutoDiscovery() {
        let pac = ProxyManager.parsePAC("""
        URL: http://proxy.local/proxy.pac
        Enabled: No
        """)
        #expect(pac.url == "http://proxy.local/proxy.pac")
        #expect(pac.enabled == false)

        #expect(ProxyManager.parseAutoDiscovery("Auto Proxy Discovery: On") == true)
        #expect(ProxyManager.parseAutoDiscovery("Auto Proxy Discovery: Off") == false)
        #expect(ProxyManager.parseAutoDiscovery("") == false)
    }

    @Test func parsesBypassList() {
        #expect(
            ProxyManager.parseBypass("*.local\n192.168.1.*\nlocalhost")
                == ["*.local", "192.168.1.*", "localhost"]
        )
        #expect(
            ProxyManager.parseBypass("There aren't any bypass domains set on Wi-Fi.")
                == []
        )
        #expect(
            ProxyManager.parseBypass("** Error: Unable to find item in network database.")
                == []
        )
    }

    @Test func parsesEditorDomainText() {
        #expect(
            ProxyManager.parseDomains("*.local   192.168.1.*, localhost,*.local")
                == ["*.local", "192.168.1.*", "localhost"]
        )
        #expect(ProxyManager.parseDomains("   ") == [])
    }

    @Test func enableCommandsWriteBothProtocolsAndBypass() {
        let commands = ProxyManager.enableCommands(
            service: "Wi-Fi",
            host: "127.0.0.1",
            port: 7890,
            bypassDomains: ProxyManager.recommendedBypassDomains
        )
        #expect(commands == [
            "/usr/sbin/networksetup -setwebproxy 'Wi-Fi' '127.0.0.1' 7890",
            "/usr/sbin/networksetup -setsecurewebproxy 'Wi-Fi' '127.0.0.1' 7890",
            "/usr/sbin/networksetup -setwebproxystate 'Wi-Fi' on",
            "/usr/sbin/networksetup -setsecurewebproxystate 'Wi-Fi' on",
            "/usr/sbin/networksetup -setproxybypassdomains 'Wi-Fi' "
                + "'*.local' '169.254/16' '192.168.1.*' 'localhost' '127.0.0.1'",
        ])
    }

    @Test func enableWithoutBypassKeepsExistingList() {
        let commands = ProxyManager.enableCommands(
            service: "Ethernet",
            host: "proxy.local",
            port: 8080,
            bypassDomains: []
        )
        #expect(commands.count == 4)
        #expect(!commands.contains { $0.contains("-setproxybypassdomains") })
    }

    @Test func disableOnlyTurnsStatesOff() {
        let commands = ProxyManager.disableCommands(service: "Wi-Fi")
        #expect(commands == [
            "/usr/sbin/networksetup -setwebproxystate 'Wi-Fi' off",
            "/usr/sbin/networksetup -setsecurewebproxystate 'Wi-Fi' off",
        ])
    }

    @Test func bypassCommandsRejectEmptyLists() {
        #expect(ProxyManager.bypassCommands(service: "Wi-Fi", domains: []) == [])
        #expect(
            ProxyManager.bypassCommands(service: "Wi-Fi", domains: ["localhost"])
                == ["/usr/sbin/networksetup -setproxybypassdomains 'Wi-Fi' 'localhost'"]
        )
    }

    @Test func shellQuotingHandlesSpacesAndApostrophes() {
        #expect(ProxyManager.shellQuote("Wi-Fi") == "'Wi-Fi'")
        #expect(ProxyManager.shellQuote("proxy's host") == "'proxy'\\''s host'")
    }

    @Test func appleScriptEscapesQuotesAndBackslashes() {
        let source = ProxyManager.appleScript(
            for: ["/usr/sbin/networksetup -setautoproxyurl 'Wi-Fi' 'http://a/\"b\\c'"]
        )
        #expect(source.hasPrefix("do shell script \""))
        #expect(source.hasSuffix("\" with administrator privileges"))
        #expect(source.contains("\\\""))
        #expect(source.contains("\\\\"))
        #expect(!source.contains("\n"))
    }

    @Test func sharedEndpointPrefersHTTP() {
        let settings = ServiceProxySettings(
            service: "Wi-Fi",
            httpServer: "127.0.0.1",
            httpPort: 7890,
            httpsServer: "10.0.0.2",
            httpsPort: 8443
        )
        #expect(settings.sharedServer == "127.0.0.1")
        #expect(settings.sharedPort == 7890)

        let httpsOnly = ServiceProxySettings(
            service: "Wi-Fi",
            httpsServer: "10.0.0.2",
            httpsPort: 8443
        )
        #expect(httpsOnly.sharedServer == "10.0.0.2")
        #expect(httpsOnly.sharedPort == 8443)
    }

    @Test func sharedEndpointPrefersTheEnabledProtocol() {
        // HTTP retains an old address while disabled; HTTPS is the live one.
        let staleHTTP = ServiceProxySettings(
            service: "Wi-Fi",
            httpEnabled: false,
            httpServer: "127.0.0.1",
            httpPort: 7890,
            httpsEnabled: true,
            httpsServer: "10.0.0.2",
            httpsPort: 8443
        )
        #expect(staleHTTP.sharedServer == "10.0.0.2")
        #expect(staleHTTP.sharedPort == 8443)
    }
}

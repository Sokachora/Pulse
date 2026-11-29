import Foundation
import SystemConfiguration
import Testing
@testable import Pulse

@Suite("Proxy reader")
struct ProxyReaderTests {
    private let httpEnable = kSCPropNetProxiesHTTPEnable as String
    private let httpHost = kSCPropNetProxiesHTTPProxy as String
    private let httpPort = kSCPropNetProxiesHTTPPort as String
    private let httpsEnable = kSCPropNetProxiesHTTPSEnable as String
    private let httpsHost = kSCPropNetProxiesHTTPSProxy as String
    private let httpsPort = kSCPropNetProxiesHTTPSPort as String
    private let socksEnable = kSCPropNetProxiesSOCKSEnable as String
    private let socksHost = kSCPropNetProxiesSOCKSProxy as String
    private let socksPort = kSCPropNetProxiesSOCKSPort as String
    private let pacEnable = kSCPropNetProxiesProxyAutoConfigEnable as String
    private let pacURL = kSCPropNetProxiesProxyAutoConfigURLString as String
    private let autoEnable = kSCPropNetProxiesProxyAutoDiscoveryEnable as String

    @Test func disabledProxyReturnsNil() {
        let proxies: [String: Any] = [
            httpEnable: 0,
            httpsEnable: 0,
            socksEnable: 0,
            pacEnable: 0,
            autoEnable: 0,
        ]
        #expect(ProxyReader.summary(from: proxies) == nil)
    }

    @Test func socksWinsWhenAllAreEnabled() {
        let proxies: [String: Any] = [
            httpEnable: 1,
            httpHost: "127.0.0.1",
            httpPort: 7890,
            httpsEnable: 1,
            httpsHost: "127.0.0.1",
            httpsPort: 7890,
            socksEnable: 1,
            socksHost: "127.0.0.1",
            socksPort: 7891,
        ]
        let summary = ProxyReader.summary(from: proxies)
        #expect(summary?.kind == .socks)
        #expect(summary?.displayText == "127.0.0.1:7891")
        #expect(summary?.detailText == "SOCKS 127.0.0.1:7891")
    }

    @Test func httpsIsPreferredOverHTTP() {
        let proxies: [String: Any] = [
            httpEnable: 1,
            httpHost: "10.0.0.2",
            httpPort: 8080,
            httpsEnable: 1,
            httpsHost: "10.0.0.2",
            httpsPort: 8443,
        ]
        let summary = ProxyReader.summary(from: proxies)
        #expect(summary?.kind == .https)
        #expect(summary?.displayText == "10.0.0.2:8443")
    }

    @Test func httpWithoutPortFallsBackToHost() {
        let proxies: [String: Any] = [
            httpEnable: true,
            httpHost: "proxy.local",
        ]
        let summary = ProxyReader.summary(from: proxies)
        #expect(summary?.kind == .http)
        #expect(summary?.displayText == "proxy.local")
        #expect(summary?.detailText == "HTTP proxy.local")
    }

    @Test func pacAndAutoDiscoveryAreReported() {
        let pac: [String: Any] = [
            pacEnable: 1,
            pacURL: "http://proxy.local/proxy.pac",
        ]
        #expect(ProxyReader.summary(from: pac)?.kind == .pac)
        #expect(ProxyReader.summary(from: pac)?.displayText == "PAC")
        #expect(
            ProxyReader.summary(from: pac)?.detailText
                == "PAC http://proxy.local/proxy.pac"
        )

        let auto: [String: Any] = [autoEnable: 1]
        #expect(ProxyReader.summary(from: auto)?.kind == .auto)
        #expect(ProxyReader.summary(from: auto)?.displayText == "自动发现")
    }

    @Test func enabledProxyWithoutHostFallsThrough() {
        let proxies: [String: Any] = [
            httpsEnable: 1,
            httpEnable: 1,
            httpHost: "127.0.0.1",
            httpPort: 7890,
        ]
        let summary = ProxyReader.summary(from: proxies)
        #expect(summary?.kind == .http)
        #expect(summary?.displayText == "127.0.0.1:7890")
    }

    @Test func configurationKeepsEveryEnabledProtocol() {
        let proxies: [String: Any] = [
            httpEnable: 1,
            httpHost: "127.0.0.1",
            httpPort: 7890,
            httpsEnable: 1,
            httpsHost: "127.0.0.1",
            httpsPort: 7890,
            socksEnable: 1,
            socksHost: "127.0.0.1",
            socksPort: 7891,
            pacEnable: 1,
            pacURL: "http://proxy.local/proxy.pac",
        ]
        let configuration = ProxyReader.configuration(from: proxies)
        #expect(configuration?.http?.displayText == "127.0.0.1:7890")
        #expect(configuration?.https?.displayText == "127.0.0.1:7890")
        #expect(configuration?.socks?.displayText == "127.0.0.1:7891")
        #expect(configuration?.pacURL == "http://proxy.local/proxy.pac")
        #expect(configuration?.summary?.kind == .socks)
        #expect(configuration?.entries.count == 4)
    }

    @Test func autoDiscoveryOnlyConfigurationIsEnabled() {
        let configuration = ProxyReader.configuration(from: [autoEnable: 1])
        #expect(configuration?.isEnabled == true)
        #expect(configuration?.summary?.kind == .auto)
        #expect(configuration?.entries.first?.label == "自动发现")
    }
}

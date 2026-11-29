import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import BookmaniaCore

/// Cloudflare's checks in the extensions' requests (E-2): telling them, and the cookies for the request sent again.
@Suite struct CloudflareChallengeTests {
    private let page = Data(#"<html><title>Just a moment...</title><script src="/cdn-cgi/challenge-platform/h/b/orchestrate/chl_page/v1"></script></html>"#.utf8)

    @Test func challengesAreTold() {
        #expect(CloudflareChallenge.isChallenge(status: 403, headers: ["CF-Mitigated": "challenge"], body: nil))
        #expect(CloudflareChallenge.isChallenge(status: 503, headers: ["Server": "cloudflare"], body: page))
        #expect(CloudflareChallenge.isChallenge(status: 403, headers: ["server": "cloudflare"], body: page))
    }

    @Test func otherAnswersAreNot() {
        // A site's own 403 behind Cloudflare, an answer that is not an error, and a challenge-like page from elsewhere.
        #expect(!CloudflareChallenge.isChallenge(status: 403, headers: ["Server": "cloudflare"], body: Data("Forbidden".utf8)))
        #expect(!CloudflareChallenge.isChallenge(status: 200, headers: ["cf-mitigated": "challenge"], body: page))
        #expect(!CloudflareChallenge.isChallenge(status: 403, headers: ["Server": "nginx"], body: page))
        #expect(!CloudflareChallenge.isChallenge(status: 404, headers: ["Server": "cloudflare"], body: page))
    }

    @Test func theRetryKeepsTheRequestsCookies() {
        let clearance = HostCookie(name: "cf_clearance", value: "new", domain: ".example.com")
        let bm = HostCookie(name: "__cf_bm", value: "x", domain: ".example.com")
        #expect(CloudflareChallenge.cookieHeader(existing: "a=1; cf_clearance=old", adding: [clearance, bm])
                == "a=1; cf_clearance=new; __cf_bm=x")
        #expect(CloudflareChallenge.cookieHeader(existing: nil, adding: [clearance]) == "cf_clearance=new")
        #expect(CloudflareChallenge.cookieHeader(existing: " b=2 ;; ", adding: []) == "b=2")
    }

    @Test func webViewCookies() throws {
        let expires = Date(timeIntervalSince1970: 1_800_000_000)
        let domainCookie = try #require(HTTPCookie(properties: [
            .name: "cf_clearance", .value: "v", .domain: ".example.com", .path: "/", .expires: expires, .secure: "TRUE",
        ]))
        let cookie = HostCookie(domainCookie)
        #expect(cookie.name == "cf_clearance" && cookie.value == "v" && cookie.domain == ".example.com")
        #expect(!cookie.hostOnly && cookie.secure && cookie.expiresAt == 1_800_000_000_000)
        #expect(cookie.applies(to: "www.example.com") && cookie.applies(to: "example.com"))
        #expect(!cookie.applies(to: "notexample.com"))
        let hostCookie = try #require(HTTPCookie(properties: [.name: "a", .value: "1", .domain: "127.0.0.1", .path: "/"]))
        let local = HostCookie(hostCookie)
        #expect(local.hostOnly && local.expiresAt == nil)
        #expect(local.applies(to: "127.0.0.1") && !local.applies(to: "x.127.0.0.1"))
    }

    @Test func theClearanceIsTheSitesCookies() throws {
        let url = try #require(URL(string: "https://www.example.com/manga/1"))
        let bm = HostCookie(name: "__cf_bm", value: "x", domain: ".example.com")
        let other = HostCookie(name: "cf_clearance", value: "y", domain: "other.test", hostOnly: true)
        #expect(CloudflareChallenge.clearance([bm, other], for: url) == nil)
        let clearance = HostCookie(name: "cf_clearance", value: "z", domain: ".example.com")
        #expect(CloudflareChallenge.clearance([bm, other, clearance], for: url) == [bm, clearance])
    }

    @Test func theCookiesGoToTheHostsJar() async throws {
        let transport = RecordingTransport(replies: ["net.cookies.set": Data("{}".utf8)])
        let client = ExtensionHostClient(transport: transport)
        try await client.setCookies([HostCookie(name: "cf_clearance", value: "z", domain: ".example.com", secure: true)],
                                    for: "https://www.example.com/manga/1")
        let sent = try #require(transport.sent.first)
        #expect(sent.method == "net.cookies.set")
        let params = try #require(try JSONSerialization.jsonObject(with: sent.params) as? [String: Any])
        #expect(params["url"] as? String == "https://www.example.com/manga/1")
        let cookies = try #require(params["cookies"] as? [[String: Any]])
        #expect(cookies.first?["name"] as? String == "cf_clearance")
        #expect(cookies.first?["domain"] as? String == ".example.com")
        #expect(cookies.first?["secure"] as? Bool == true)
        #expect(cookies.first?["hostOnly"] as? Bool == false)
        // A session cookie has no expiry (the host's CookieDto: null).
        #expect(cookies.first?["expiresAt"] == nil)
    }
}

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A cookie of the extension host's cookie jar (`CookieDto`), as `net.cookies.set` takes it.
public struct HostCookie: Codable, Sendable, Equatable {
    public var name: String
    public var value: String
    /// The host, or for a domain cookie the domain (OkHttp drops a leading ".").
    public var domain: String
    public var path: String
    /// Milliseconds since 1970; nil for a session cookie.
    public var expiresAt: Int64?
    public var secure: Bool
    public var httpOnly: Bool
    /// Sent to `domain` only, not to its subdomains.
    public var hostOnly: Bool

    public init(name: String, value: String, domain: String, path: String = "/", expiresAt: Int64? = nil,
                secure: Bool = false, httpOnly: Bool = false, hostOnly: Bool = false) {
        self.name = name
        self.value = value
        self.domain = domain
        self.path = path
        self.expiresAt = expiresAt
        self.secure = secure
        self.httpOnly = httpOnly
        self.hostOnly = hostOnly
    }

    /// A cookie of a web view's store. Its domain starts with "." when it is a domain cookie (one a Domain attribute
    /// set, sent to subdomains too); without it the cookie is the host's only.
    public init(_ cookie: HTTPCookie) {
        self.init(name: cookie.name, value: cookie.value, domain: cookie.domain, path: cookie.path,
                  expiresAt: cookie.expiresDate.map { Int64(($0.timeIntervalSince1970 * 1000).rounded()) },
                  secure: cookie.isSecure, httpOnly: cookie.isHTTPOnly, hostOnly: !cookie.domain.hasPrefix("."))
    }

    /// Whether the cookie goes with requests to `host`.
    public func applies(to host: String) -> Bool {
        let host = host.lowercased()
        let domain = self.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if hostOnly { return host == domain }
        return host == domain || host.hasSuffix("." + domain)
    }
}

/// Cloudflare's checks ("Just a moment..."), which an extension's request can get instead of the page it asked for
/// (E-2). The extension host leaves them to the app when the app performs the requests (BinaryNativeNet: the app may
/// hold the request while the check is shown): the app shows the page in a web view, where Cloudflare's script runs and
/// the user completes the check if it asks for that, and takes the clearance cookie it sets. The cookies go to the
/// host's cookie jar (the source's next requests send them) and with the request sent again.
public enum CloudflareChallenge {
    /// The cookie Cloudflare sets once its check passed.
    public static let clearanceCookie = "cf_clearance"

    /// Whether a response is a Cloudflare check: a 403 or 503 that Cloudflare marks (`cf-mitigated: challenge`), or a
    /// Cloudflare server's answer with its check page (as Tachiyomi's CloudflareInterceptor tells them).
    public static func isChallenge(status: Int, headers: [String: String], body: Data?) -> Bool {
        guard status == 403 || status == 503 else { return false }
        var lower: [String: String] = [:]
        for (name, value) in headers { lower[name.lowercased()] = value }
        if lower["cf-mitigated"]?.lowercased() == "challenge" { return true }
        guard let server = lower["server"]?.lowercased(), server.contains("cloudflare") else { return false }
        guard let body, let text = String(data: body.prefix(512 * 1024), encoding: .utf8) else { return false }
        return ["/cdn-cgi/challenge-platform/", "challenge-form", "cf-chl-", "cf_chl_"].contains { text.contains($0) }
    }

    /// The Cookie header to send the request again with: its cookies, with `cookies` added (one of the same name
    /// replaced), "name=value; name=value".
    public static func cookieHeader(existing: String?, adding cookies: [HostCookie]) -> String {
        var items: [(name: String, text: String)] = []
        for part in (existing ?? "").split(separator: ";") {
            let text = part.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { continue }
            let name = text.split(separator: "=", maxSplits: 1).first.map(String.init) ?? text
            items.append((name, text))
        }
        for cookie in cookies {
            let text = "\(cookie.name)=\(cookie.value)"
            if let index = items.firstIndex(where: { $0.name == cookie.name }) {
                items[index].text = text
            } else {
                items.append((cookie.name, text))
            }
        }
        return items.map(\.text).joined(separator: "; ")
    }

    /// The cookies of `all` that go with requests to `url`'s host; nil when the clearance cookie is not among them yet.
    public static func clearance(_ all: [HostCookie], for url: URL) -> [HostCookie]? {
        guard let host = url.host else { return nil }
        let cookies = all.filter { $0.applies(to: host) }
        return cookies.contains { $0.name == clearanceCookie } ? cookies : nil
    }

    /// The host's error when the check was not passed (cancelled, timed out, or nowhere to show it).
    public static func error(url: String, reason: String) -> HostError {
        HostError(code: "CLOUDFLARE", message: "Blocked by Cloudflare: \(reason)", retryable: true, url: url)
    }
}

extension ExtensionHostClient {
    /// Puts cookies in the host's cookie jar for `url` (`net.cookies.set`), so that the source's next requests send
    /// them.
    public func setCookies(_ cookies: [HostCookie], for url: String) async throws {
        let _: Empty = try await call("net.cookies.set", CookiesParams(url: url, cookies: cookies))
    }

    struct CookiesParams: Codable {
        var url: String
        var cookies: [HostCookie]
    }
}

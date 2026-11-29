import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// An extension's HTTP request that the host asks the app to perform (`net.fetch`; on the device the body travels as
/// raw bytes beside this JSON). The host expects exactly one request: redirects are not followed and no cookie jar
/// is used (OkHttp in the host follows redirects and keeps the cookies), and the body it gets back is content-decoded.
public struct FetchRequest: Codable, Sendable, Equatable {
    public var id: String
    public var url: String
    public var method: String
    /// `[name, value]` pairs in order; a name can repeat.
    public var headers: [[String]]
    public var timeoutMillis: Int64

    public init(id: String, url: String, method: String, headers: [[String]], timeoutMillis: Int64) {
        self.id = id
        self.url = url
        self.method = method
        self.headers = headers
        self.timeoutMillis = timeoutMillis
    }
}

/// The app's answer (`net.fetchResult` without the body).
public struct FetchResult: Codable, Sendable, Equatable {
    public var id: String
    public var code: Int
    public var message: String
    public var headers: [[String]]
    public var `protocol`: String?
    public var error: HostError?

    public init(id: String, code: Int = 0, message: String = "", headers: [[String]] = [], `protocol`: String? = nil,
                error: HostError? = nil) {
        self.id = id
        self.code = code
        self.message = message
        self.headers = headers
        self.protocol = `protocol`
        self.error = error
    }

    public static func failure(_ id: String, _ error: HostError) -> FetchResult {
        FetchResult(id: id, error: error)
    }
}

/// Turns a FetchRequest into a URLRequest and a response into a FetchResult, the way the host expects.
public enum ExtensionFetch {
    /// Headers the app's network stack sets itself. Accept-Encoding: URLSession asks for, and decodes, what it can
    /// decode (gzip, deflate, br); an encoding the extension asked for that it cannot decode would reach the host
    /// still encoded.
    static let managedRequestHeaders: Set<String> = ["accept-encoding", "content-length", "host", "connection"]

    /// The URLRequest for `request`: only http and https (an extension must not read the app's files through
    /// `file:` or other schemes), the headers in order (repeated ones joined, Cookie with "; "), no cookies or cache of
    /// the app's own.
    public static func urlRequest(_ request: FetchRequest, body: Data?) throws -> URLRequest {
        guard let url = URL(string: request.url), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https", url.host != nil else {
            throw HostError(code: "NETWORK", message: "Unsupported URL: \(request.url)", url: request.url)
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method.isEmpty ? "GET" : request.method.uppercased()
        urlRequest.timeoutInterval = max(1, Double(request.timeoutMillis) / 1000)
        urlRequest.httpShouldHandleCookies = false
        urlRequest.cachePolicy = .reloadIgnoringLocalCacheData
        for (name, value) in joinedHeaders(request.headers) {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        if let body, !body.isEmpty || request.method.uppercased() != "GET" {
            urlRequest.httpBody = body
        }
        return urlRequest
    }

    /// The request's headers by name, in the order each name first appears; repeated values are joined (", ", or "; "
    /// for Cookie, RFC 6265 section 5.4). The headers the network stack sets itself are left out.
    static func joinedHeaders(_ pairs: [[String]]) -> [(String, String)] {
        var order: [String] = []
        var values: [String: (name: String, values: [String])] = [:]
        for pair in pairs where pair.count == 2 {
            let key = pair[0].lowercased()
            if managedRequestHeaders.contains(key) || pair[0].isEmpty { continue }
            if values[key] == nil {
                order.append(key)
                values[key] = (pair[0], [])
            }
            values[key]!.values.append(pair[1])
        }
        return order.map { key in
            let entry = values[key]!
            return (entry.name, entry.values.joined(separator: key == "cookie" ? "; " : ", "))
        }
    }

    /// The FetchResult for a response. URLSession joins repeated headers into one value; Set-Cookie is split back
    /// into one header per cookie. The body is already decoded, so Content-Encoding (and Content-Length, which was
    /// the encoded length) is left out when URLSession decoded it.
    public static func result(id: String, response: HTTPURLResponse, `protocol`: String? = nil) -> FetchResult {
        var headers: [[String]] = []
        var encoding: String?
        for (key, value) in response.allHeaderFields {
            guard let name = key as? String else { continue }
            let text = "\(value)"
            if name.lowercased() == "content-encoding" { encoding = text.lowercased() }
        }
        let decoded = encoding.map { decodedEncodings.contains($0.trimmingCharacters(in: .whitespaces)) } ?? false
        for (key, value) in response.allHeaderFields {
            guard let name = key as? String else { continue }
            let text = "\(value)"
            switch name.lowercased() {
            case "set-cookie":
                headers += splitSetCookie(text).map { [name, $0] }
            case "content-encoding", "content-length":
                if !decoded { headers.append([name, text]) }
            default:
                headers.append([name, text])
            }
        }
        headers.sort { $0[0].lowercased() < $1[0].lowercased() }
        return FetchResult(id: id, code: response.statusCode, message: "", headers: headers, protocol: `protocol`)
    }

    /// The encodings URLSession decodes.
    static let decodedEncodings: Set<String> = ["gzip", "x-gzip", "deflate", "br", "identity"]

    /// Several Set-Cookie headers that were joined with ", " (as URLSession does), split again. A comma starts a new
    /// cookie only when `name=` follows it, so the comma in an Expires date stays.
    public static func splitSetCookie(_ joined: String) -> [String] {
        var cookies: [String] = []
        var current = ""
        let characters = Array(joined)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if character == ",", startsCookie(characters, after: index) {
                cookies.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
            index += 1
        }
        let last = current.trimmingCharacters(in: .whitespaces)
        if !last.isEmpty { cookies.append(last) }
        return cookies.filter { !$0.isEmpty }
    }

    /// Whether `name=` (a token without spaces, ";" or ",") follows the comma at `index`.
    private static func startsCookie(_ characters: [Character], after index: Int) -> Bool {
        var i = index + 1
        while i < characters.count, characters[i] == " " || characters[i] == "\t" { i += 1 }
        let start = i
        while i < characters.count, !" \t;,=".contains(characters[i]) { i += 1 }
        return i > start && i < characters.count && characters[i] == "="
    }

    /// The host's error for a failed request: TIMEOUT, CANCELLED, or NETWORK (retryable when it may be passing).
    public static func error(_ error: Error, url: String) -> HostError {
        guard let urlError = error as? URLError else {
            return HostError(code: "NETWORK", message: "\(error)", url: url)
        }
        switch urlError.code {
        case .timedOut:
            return HostError(code: "TIMEOUT", message: "Timed out: \(url)", retryable: true, url: url)
        case .cancelled:
            return HostError(code: "CANCELLED", message: "Canceled", url: url)
        case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
             .internationalRoamingOff, .dataNotAllowed:
            return HostError(code: "NETWORK", message: urlError.localizedDescription, retryable: true, url: url)
        default:
            return HostError(code: "NETWORK", message: urlError.localizedDescription, url: url)
        }
    }
}

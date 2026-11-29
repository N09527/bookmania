import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import BookmaniaCore

/// The extension host's protocol as Bookmania reads and writes it, against the runtime's own examples
/// (ios/Vendor/oneechan-runtime/contract/fixtures: the host's tests check that it writes exactly these). The tests that
/// read them need the runtime's submodule.
@Suite struct ExtensionProtocolTests {
    static let fixtures: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // BookmaniaCoreTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // BookmaniaCore
        .deletingLastPathComponent() // ios
        .appendingPathComponent("Vendor/oneechan-runtime/contract/fixtures")

    static var haveFixtures: Bool { FileManager.default.fileExists(atPath: fixtures.appendingPathComponent("hello.json").path) }

    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: Self.fixtures.appendingPathComponent(name))
    }

    private func decode<T: Decodable>(_ type: T.Type, _ name: String) throws -> T {
        try JSONDecoder().decode(type, from: try fixture(name))
    }

    private func object(_ data: Data) throws -> NSDictionary {
        NSDictionary(dictionary: try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any]))
    }

    @Test(.enabled(if: haveFixtures, "the runtime's submodule is not checked out"))
    func decodesTheHostsExamples() throws {
        let hello = try decode(HostHello.self, "hello.json")
        #expect(hello.protocolVersion == 1)
        #expect(hello.libVersionMin == 1.3)
        #expect(hello.engines["js"] == "javascriptcore")

        let repo = try decode(ExtensionRepo.self, "repo.json")
        #expect(repo.indexUrl == "https://github.com/keiyoushi/extensions/raw/repo/index.pb")
        #expect(repo.enabled)
        #expect(try !decode(ExtensionRepo.self, "repo_disabled.json").enabled)

        let available = try #require(try decode([AvailableExtension].self, "available_extensions.json").first)
        #expect(available.pkgName == "eu.kanade.tachiyomi.extension.all.kavita")
        #expect(available.contentWarning == .safe)
        #expect(available.sources.first?.id == "7266875667263635239")
        #expect(available.jarUrl == nil)

        let installed = try #require(try decode([InstalledExtension].self, "installed_extensions.json").first)
        #expect(installed.isTrusted)
        #expect(installed.sources.first?.supportsLatest == true)
        #expect(try decode([ExtensionSource].self, "sources.json").first?.versionId == 1)
    }

    @Test(.enabled(if: haveFixtures, "the runtime's submodule is not checked out"))
    func decodesEvents() throws {
        guard case let .progress(progress) = try HostEvent.decode(try fixture("event_ext_progress.json")) else {
            Issue.record("not a progress event")
            return
        }
        #expect(progress.phase == .convert)
        #expect(progress.fraction == 0.5)
        #expect(!progress.phase.isFinished)

        guard case let .toast(toast) = try HostEvent.decode(try fixture("event_host_toast.json")) else {
            Issue.record("not a toast event")
            return
        }
        #expect(toast.long)
        #expect(try HostEvent.decode(Data(#"{"event":"webview.command","data":{}}"#.utf8)) == .other("webview.command"))
    }

    @Test func unknownValuesOfANewerHostStillDecode() throws {
        let progress = #"{"jobId":"j","pkgName":null,"phase":"SOMETHING_NEW","extra":1}"#
        #expect(try JSONDecoder().decode(ExtensionProgress.self, from: Data(progress.utf8)).phase == .unknown)
        let source = #"{"id":"1","name":"S","lang":"en","pkgName":"p","supportsLatest":false,"isConfigurable":false,"contentWarning":"OTHER"}"#
        #expect(try JSONDecoder().decode(ExtensionSource.self, from: Data(source.utf8)).contentWarning == .unknown)
    }

    @Test(.enabled(if: haveFixtures, "the runtime's submodule is not checked out"))
    func hostErrorsAreThrown() throws {
        let response = try fixture("rpc_response_error.json")
        do {
            let _: HostHello = try ExtensionHostClient.decodeResponse(response)
            Issue.record("no error thrown")
        } catch let error as HostError {
            #expect(error.code == "CLOUDFLARE")
            #expect(error.httpStatus == 403)
            #expect(error.sourceId == "7266875667263635239")
            #expect(error.retryable)
        }
        struct Cancelled: Decodable { var cancelled: Bool }
        let ok: Cancelled = try ExtensionHostClient.decodeResponse(try fixture("rpc_response_ok.json"))
        #expect(ok.cancelled)
    }

    @Test(.enabled(if: haveFixtures, "the runtime's submodule is not checked out"))
    func theClientSendsTheHostsRequests() async throws {
        let transport = RecordingTransport(replies: [
            "repo.add": try fixture("repo.json"),
            "ext.install": Data(#"{"jobId":"job-1"}"#.utf8),
            "ext.uninstall": Data("{}".utf8),
        ])
        let client = ExtensionHostClient(transport: transport)
        let repo = try await client.addRepo("https://example.test/index.min.json")
        #expect(repo.name == "Keiyoushi")
        let job = try await client.install("p.k", repoIndexUrl: "https://example.test/index.min.json")
        #expect(job == "job-1")
        try await client.uninstall("p.k")
        let sent = transport.sent
        #expect(sent.map(\.method) == ["repo.add", "ext.install", "ext.uninstall"])
        #expect(try JSONSerialization.jsonObject(with: sent[0].params) as? [String: String]
                == ["url": "https://example.test/index.min.json"])
        #expect(try JSONSerialization.jsonObject(with: sent[1].params) as? [String: String]
                == ["pkgName": "p.k", "repoIndexUrl": "https://example.test/index.min.json"])
    }

    // MARK: net.fetch

    @Test(.enabled(if: haveFixtures, "the runtime's submodule is not checked out"))
    func fetchRequestFromTheHostsExample() throws {
        let request = try decode(FetchRequest.self, "net_fetch_event.json")
        #expect(request.method == "POST")
        let urlRequest = try ExtensionFetch.urlRequest(request, body: Data("{}".utf8))
        #expect(urlRequest.url?.absoluteString == "https://site.test/page?q=1")
        #expect(urlRequest.httpMethod == "POST")
        #expect(urlRequest.value(forHTTPHeaderField: "User-Agent") == "UA/1")
        #expect(urlRequest.value(forHTTPHeaderField: "Cookie") == "a=1; b=2")
        #expect(urlRequest.httpBody == Data("{}".utf8))
        #expect(urlRequest.timeoutInterval == 30)
        #expect(!urlRequest.httpShouldHandleCookies)
    }

    @Test func fetchLeavesOutHeadersTheNetworkStackSets() throws {
        let request = FetchRequest(id: "1", url: "https://site.test/", method: "get", headers: [
            ["Accept-Encoding", "gzip"], ["Accept", "text/html"], ["accept", "*/*"], ["Content-Length", "3"], ["X"],
        ], timeoutMillis: 10)
        let urlRequest = try ExtensionFetch.urlRequest(request, body: nil)
        #expect(urlRequest.httpMethod == "GET")
        #expect(urlRequest.value(forHTTPHeaderField: "Accept-Encoding") == nil)
        #expect(urlRequest.value(forHTTPHeaderField: "Content-Length") == nil)
        #expect(urlRequest.value(forHTTPHeaderField: "Accept") == "text/html, */*")
        #expect(urlRequest.timeoutInterval == 1)
        #expect(urlRequest.httpBody == nil)
    }

    @Test(arguments: ["file:///etc/passwd", "ftp://site.test/a", "data:text/plain,a", "https:///nohost", "not a url"])
    func fetchOnlyAllowsHTTP(url: String) {
        let request = FetchRequest(id: "1", url: url, method: "GET", headers: [], timeoutMillis: 1000)
        do {
            _ = try ExtensionFetch.urlRequest(request, body: nil)
            Issue.record("\(url) was allowed")
        } catch {
            #expect((error as? HostError)?.code == "NETWORK")
        }
    }

    @Test func fetchAllowsHTTPAndHTTPS() throws {
        for url in ["http://site.test/a", "https://site.test/a"] {
            _ = try ExtensionFetch.urlRequest(FetchRequest(id: "1", url: url, method: "GET", headers: [], timeoutMillis: 1000),
                                              body: nil)
        }
    }

    @Test func setCookieIsSplitAgain() {
        #expect(ExtensionFetch.splitSetCookie("a=1; Path=/; Expires=Wed, 21 Oct 2015 07:28:00 GMT, b=2; Path=/")
                == ["a=1; Path=/; Expires=Wed, 21 Oct 2015 07:28:00 GMT", "b=2; Path=/"])
        #expect(ExtensionFetch.splitSetCookie("cf_clearance=x; Path=/") == ["cf_clearance=x; Path=/"])
        #expect(ExtensionFetch.splitSetCookie("a=1,b=2,  c=3; HttpOnly") == ["a=1", "b=2", "c=3; HttpOnly"])
        #expect(ExtensionFetch.splitSetCookie("") == [])
    }

    @Test func fetchResultHeaders() throws {
        let url = try #require(URL(string: "https://site.test/page"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 302, httpVersion: "HTTP/1.1", headerFields: [
            "Location": "https://site.test/next",
            "Set-Cookie": "a=1; Path=/; Expires=Wed, 21 Oct 2015 07:28:00 GMT, b=2",
            "Content-Encoding": "gzip",
            "Content-Length": "120",
            "Content-Type": "text/html",
        ]))
        let result = ExtensionFetch.result(id: "f1", response: response)
        #expect(result.code == 302)
        #expect(result.headers.filter { $0[0] == "Set-Cookie" }.map { $0[1] }
                == ["a=1; Path=/; Expires=Wed, 21 Oct 2015 07:28:00 GMT", "b=2"])
        #expect(result.headers.first { $0[0] == "Location" }?[1] == "https://site.test/next")
        #expect(result.headers.first { $0[0].lowercased() == "content-encoding" } == nil)
        #expect(result.headers.first { $0[0].lowercased() == "content-length" } == nil)

        // An encoding URLSession does not decode stays, with its length.
        let zstd = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Encoding": "zstd", "Content-Length": "5",
        ]))
        #expect(ExtensionFetch.result(id: "f2", response: zstd).headers.map { $0[0].lowercased() }
                == ["content-encoding", "content-length"])
    }

    @Test(.enabled(if: haveFixtures, "the runtime's submodule is not checked out"))
    func fetchResultHasTheHostsShape() throws {
        // net_fetch_result.json without the body (on the device the body travels as raw bytes).
        let expected = try #require(try object(try fixture("net_fetch_result.json")).mutableCopy() as? NSMutableDictionary)
        expected.removeObject(forKey: "bodyBase64")
        let result = FetchResult(id: "f1", code: 200, message: "OK",
                                 headers: [["Content-Type", "text/html"], ["Set-Cookie", "cf_clearance=x; Path=/"]],
                                 protocol: "h2")
        #expect(try object(JSONEncoder().encode(result)) == expected)

        let failure = try #require(try object(try fixture("net_fetch_result_error.json")).mutableCopy() as? NSMutableDictionary)
        failure.removeObject(forKey: "bodyBase64")
        let error = FetchResult(id: "f2", headers: [], error: HostError(code: "CLOUDFLARE", message: "timeout"))
        #expect(try object(JSONEncoder().encode(error)) == failure)
    }

    @Test func urlErrorsBecomeTheHostsCodes() {
        let url = "https://site.test/"
        #expect(ExtensionFetch.error(URLError(.timedOut), url: url).code == "TIMEOUT")
        #expect(ExtensionFetch.error(URLError(.cancelled), url: url).code == "CANCELLED")
        #expect(ExtensionFetch.error(URLError(.notConnectedToInternet), url: url).code == "NETWORK")
        #expect(ExtensionFetch.error(URLError(.notConnectedToInternet), url: url).retryable)
        #expect(ExtensionFetch.error(URLError(.serverCertificateUntrusted), url: url).code == "NETWORK")
    }
}

/// A transport that answers each method with a canned result and remembers what was sent.
final class RecordingTransport: ExtensionTransport, @unchecked Sendable {
    private let replies: [String: Data]
    private let lock = NSLock()
    private var log: [(method: String, params: Data)] = []

    init(replies: [String: Data]) {
        self.replies = replies
    }

    var sent: [(method: String, params: Data)] { lock.lock(); defer { lock.unlock() }; return log }

    func send(method: String, params: Data) async throws -> Data {
        lock.lock()
        log.append((method, params))
        lock.unlock()
        let result = replies[method] ?? Data("{}".utf8)
        return Data(#"{"id":"1","result":"#.utf8) + result + Data("}".utf8)
    }
}

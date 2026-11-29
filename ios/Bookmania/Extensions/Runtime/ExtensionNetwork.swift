import BookmaniaCore
import Foundation

/// Performs the extension host's HTTP requests with URLSession (`net.fetch`, docs/extensions-and-sync/design.md,
/// E-2), as the host expects (ExtensionFetch): one request each, redirects not followed, no cookie storage or cache
/// of the app's own (the host's OkHttp keeps the cookies), the body content-decoded. Only http and https.
/// A Cloudflare check instead of the page is shown to the user (CloudflareSolver) while the host waits; once it
/// passed, the site's cookies go to the host's cookie jar and the request is sent again with them.
final class ExtensionNetwork: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    /// Hands the answer to request `id` to the host: the result's JSON and the body.
    typealias Reply = (_ id: Int64, _ meta: Data, _ body: Data?) -> Void

    private let reply: Reply
    private let lock = NSLock()
    private var tasks: [Int64: URLSessionTask] = [:]
    /// Set once, in init: requests come from several of the VM's threads at the same time.
    private var session: URLSession!

    init(reply: @escaping Reply) {
        self.reply = reply
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }

    /// Performs request `id` (`meta`: the `net.fetch` JSON without the body) and answers it, also when it fails.
    func perform(id: Int64, meta: Data, body: Data?) {
        let request: FetchRequest
        do {
            request = try JSONDecoder().decode(FetchRequest.self, from: meta)
        } catch {
            answer(id, .failure(String(id), HostError(code: "NETWORK", message: "Unreadable request: \(error)")), nil)
            return
        }
        let urlRequest: URLRequest
        do {
            urlRequest = try ExtensionFetch.urlRequest(request, body: body)
        } catch {
            answer(id, .failure(request.id, (error as? HostError) ?? ExtensionFetch.error(error, url: request.url)), nil)
            return
        }
        send(id, request, urlRequest, afterCheck: false)
    }

    /// Sends `urlRequest` and answers the host; a Cloudflare check is passed first (once per request).
    private func send(_ id: Int64, _ request: FetchRequest, _ urlRequest: URLRequest, afterCheck: Bool) {
        let task = session.dataTask(with: urlRequest) { [weak self] data, response, error in
            guard let self else { return }
            self.lock.withLock { _ = self.tasks.removeValue(forKey: id) }
            if let error {
                self.answer(id, .failure(request.id, ExtensionFetch.error(error, url: request.url)), nil)
            } else if let response = response as? HTTPURLResponse {
                let body = data ?? Data()
                var headers: [String: String] = [:]
                for (name, value) in response.allHeaderFields {
                    if let name = name as? String, let value = value as? String { headers[name] = value }
                }
                if !afterCheck, CloudflareChallenge.isChallenge(status: response.statusCode, headers: headers, body: body) {
                    Task { await self.passCheck(id, request, urlRequest) }
                } else {
                    self.answer(id, ExtensionFetch.result(id: request.id, response: response), body)
                }
            } else {
                self.answer(id, .failure(request.id, HostError(code: "NETWORK", message: "No HTTP response",
                                                               url: request.url)), nil)
            }
        }
        lock.withLock { tasks[id] = task }
        task.resume()
    }

    /// The site asked for a Cloudflare check: shown to the user, then the request goes again with the site's cookies,
    /// which the host's cookie jar gets too (the source's next requests send them). When the check is not passed, the
    /// host gets CLOUDFLARE.
    private func passCheck(_ id: Int64, _ request: FetchRequest, _ urlRequest: URLRequest) async {
        guard let url = urlRequest.url else { return }
        let userAgent = urlRequest.value(forHTTPHeaderField: "User-Agent")
        switch await CloudflareSolver.shared.solve(url: url, userAgent: userAgent) {
        case let .failed(reason):
            answer(id, .failure(request.id, CloudflareChallenge.error(url: request.url, reason: reason)), nil)
        case let .passed(cookies):
            try? await ExtensionRuntime.shared.client.setCookies(cookies, for: request.url)
            var again = urlRequest
            again.setValue(CloudflareChallenge.cookieHeader(existing: urlRequest.value(forHTTPHeaderField: "Cookie"),
                                                            adding: cookies), forHTTPHeaderField: "Cookie")
            send(id, request, again, afterCheck: true)
        }
    }

    /// The host no longer waits for request `id` (canceled or timed out).
    func cancel(id: Int64) {
        let task = lock.withLock { tasks.removeValue(forKey: id) }
        task?.cancel()
    }

    private func answer(_ id: Int64, _ result: FetchResult, _ body: Data?) {
        guard let meta = try? JSONEncoder().encode(result) else { return }
        reply(id, meta, body)
    }

    // MARK: URLSessionTaskDelegate

    /// Redirects are not followed: the 3xx response goes to the host, whose OkHttp follows it with its cookies.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

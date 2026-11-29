import BookmaniaCore
import Foundation

/// Performs the extension host's HTTP requests with URLSession (`net.fetch`, docs/extensions-and-sync/design.md,
/// E-2), as the host expects (ExtensionFetch): one request each, redirects not followed, no cookie storage or cache
/// of the app's own (the host's OkHttp keeps the cookies), the body content-decoded. Only http and https.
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
        let task = session.dataTask(with: urlRequest) { [weak self] data, response, error in
            guard let self else { return }
            self.lock.withLock { _ = self.tasks.removeValue(forKey: id) }
            if let error {
                self.answer(id, .failure(request.id, ExtensionFetch.error(error, url: request.url)), nil)
            } else if let response = response as? HTTPURLResponse {
                self.answer(id, ExtensionFetch.result(id: request.id, response: response), data ?? Data())
            } else {
                self.answer(id, .failure(request.id, HostError(code: "NETWORK", message: "No HTTP response",
                                                               url: request.url)), nil)
            }
        }
        lock.withLock { tasks[id] = task }
        task.resume()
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

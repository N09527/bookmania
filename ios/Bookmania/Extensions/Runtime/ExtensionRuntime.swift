import BookmaniaCore
import Foundation

extension Notification.Name {
    /// An event of the extension host (`userInfo["event"]`: its JSON), posted on the main queue.
    static let extensionHostEvent = Notification.Name("BookmaniaExtensionHostEvent")
}

/// The embedded Java VM running the extension host of the Oneechan runtime (docs/extensions-and-sync/design.md, E-1),
/// through the native shim (bm_jvm.c). The VM, its java.home and the host's jar are in the app only when it is built
/// with the package of .github/workflows/ios-jvm.yml; `isIncluded` says whether this build has them.
///
/// The VM starts once and stays until the app ends. Requests are JSON-RPC (`{"id", "method", "params"}`); each
/// reply comes back through the shim's `complete` callback. The extensions' HTTP requests come through the `fetch`
/// callback and are performed with URLSession (ExtensionNetwork, E-2). The host's events are posted as
/// `extensionHostEvent` notifications.
final class ExtensionRuntime: ExtensionTransport, @unchecked Sendable {
    static let shared = ExtensionRuntime()

    /// The typed calls of the host (BookmaniaCore), over this runtime.
    var client: ExtensionHostClient { ExtensionHostClient(transport: self) }

    enum RuntimeError: LocalizedError {
        case notIncluded
        case startFailed(String)
        case notRunning
        case badReply

        var errorDescription: String? {
            switch self {
            case .notIncluded: return NSLocalizedString("extension_runtime_not_included", comment: "")
            case let .startFailed(message): return message
            case .notRunning: return NSLocalizedString("extension_runtime_not_running", comment: "")
            case .badReply: return NSLocalizedString("extension_runtime_bad_reply", comment: "")
            }
        }
    }

    /// Where the runtime is in the app bundle (copied there by the build, see project.yml) and the host's folders.
    struct Paths {
        let javaHome: URL
        let hostJar: URL
        let options: URL
        let data: URL
        let cache: URL
        let temporary: URL

        static var app: Paths {
            let bundle = Bundle.main.bundleURL.appendingPathComponent("ExtensionRuntime", isDirectory: true)
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            return Paths(
                javaHome: bundle.appendingPathComponent("jre", isDirectory: true),
                hostJar: bundle.appendingPathComponent("host/oneechan-host.jar"),
                options: bundle.appendingPathComponent("jre/lib/oneechan-jvm.options"),
                data: support.appendingPathComponent("Bookmania/extensions", isDirectory: true),
                cache: caches.appendingPathComponent("extensions", isDirectory: true),
                temporary: FileManager.default.temporaryDirectory.appendingPathComponent("extensions", isDirectory: true)
            )
        }
    }

    private let lock = NSLock()
    private var started = false
    private var nextRequest: Int64 = 1
    private var waiting: [Int64: CheckedContinuation<Data, Error>] = [:]
    /// Starting, for callers that ask while it starts.
    private var starting: Task<Void, Error>?
    /// Performs the extensions' HTTP requests. The shim's callbacks come on the VM's threads, at the same time.
    private let network = ExtensionNetwork { id, meta, body in
        meta.withUnsafeBytes { metaBytes in
            let metaPointer = metaBytes.bindMemory(to: UInt8.self).baseAddress
            if let body {
                _ = body.withUnsafeBytes { bodyBytes in
                    bm_jvm_fetch_result(id, metaPointer, metaBytes.count, bodyBytes.bindMemory(to: UInt8.self).baseAddress,
                                        bodyBytes.count, 1)
                }
            } else {
                _ = bm_jvm_fetch_result(id, metaPointer, metaBytes.count, nil, 0, 0)
            }
        }
    }

    /// Whether this build of the app contains the VM, and its files are in the bundle.
    var isIncluded: Bool {
        let paths = Paths.app
        return bm_jvm_included() != 0 && FileManager.default.fileExists(atPath: paths.hostJar.path)
            && FileManager.default.fileExists(atPath: paths.options.path)
    }

    var isRunning: Bool { lock.withLock { started } }

    /// The options of the VM: the common ones, then the runtime's own list (jre/lib/oneechan-jvm.options, one per line,
    /// `#` comments) with ${dataDir}, ${cacheDir}, ${tmpDir} and ${javaHome} filled in.
    static func options(_ paths: Paths, maxHeapMB: Int = 512) throws -> [String] {
        var options = [
            "-Djava.class.path=\(paths.hostJar.path)",
            "-Djava.io.tmpdir=\(paths.temporary.path)",
            "-Duser.home=\(paths.data.path)",
            "-Xmx\(maxHeapMB)m",
            "-Djava.awt.headless=true",
            "-Dfile.encoding=UTF-8",
            "-Djava.home=\(paths.javaHome.path)",
        ]
        let text = try String(contentsOf: paths.options, encoding: .utf8)
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            options.append(line
                .replacingOccurrences(of: "${dataDir}", with: paths.data.path)
                .replacingOccurrences(of: "${cacheDir}", with: paths.cache.path)
                .replacingOccurrences(of: "${tmpDir}", with: paths.temporary.path)
                .replacingOccurrences(of: "${javaHome}", with: paths.javaHome.path))
        }
        return options
    }

    /// Starts the VM and the host, and sets the host up (`host.init`: the app performs the extensions' HTTP requests;
    /// no WebView). Once: later calls wait for the first, or return at once. Starting takes a while in an interpreter.
    func start() async throws {
        let task: Task<Void, Error> = lock.withLock {
            if let starting { return starting }
            let task = Task { try await self.boot() }
            starting = task
            return task
        }
        do {
            try await task.value
        } catch {
            // The next call tries again (the VM only once: boot skips it when it runs).
            lock.withLock { starting = nil }
            throw error
        }
    }

    private func boot() async throws {
        guard isIncluded else { throw RuntimeError.notIncluded }
        if !isRunning {
            try await startVM()
        }
        try await client.initialize(HostInitParams(nativeNet: true, webView: false))
    }

    /// The runtime's log (the VM's messages, the shim's steps, an exit or abort of the VM) of this start, and of the
    /// one before it (kept, so that it can be read after the app ended).
    static var logs: [URL] {
        let cache = Paths.app.cache
        return [cache.appendingPathComponent("vm.log"), cache.appendingPathComponent("vm.previous.log")]
    }

    private func startVM() async throws {
        let paths = Paths.app
        for folder in [paths.data, paths.cache, paths.temporary] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let logs = Self.logs
        try? FileManager.default.removeItem(at: logs[1])
        try? FileManager.default.moveItem(at: logs[0], to: logs[1])
        bm_jvm_set_log(logs[0].path)
        // The UI tests ask for the process's stderr too (the extension host's Java stack traces go there).
        if ProcessInfo.processInfo.environment["BM_EXTENSION_STDERR"] != nil {
            freopen(paths.cache.appendingPathComponent("stderr.log").path, "a", stderr)
        }
        let options = try Self.options(paths)
        let config = try JSONSerialization.data(withJSONObject: [
            "dataDir": paths.data.path, "cacheDir": paths.cache.path, "tmpDir": paths.temporary.path,
        ])
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callbacks = bm_jvm_callbacks(
            context: context,
            complete: { context, requestId, bytes, length in
                guard let context, let bytes else { return }
                Unmanaged<ExtensionRuntime>.fromOpaque(context).takeUnretainedValue()
                    .completed(requestId, Data(bytes: bytes, count: length))
            },
            emit: { context, bytes, length in
                guard let context, let bytes else { return }
                Unmanaged<ExtensionRuntime>.fromOpaque(context).takeUnretainedValue().emitted(Data(bytes: bytes, count: length))
            },
            fetch: { context, id, meta, metaLength, body, bodyLength, hasBody in
                guard let context, let meta else { return }
                let requestBody = hasBody != 0 ? (body.map { Data(bytes: $0, count: bodyLength) } ?? Data()) : nil
                Unmanaged<ExtensionRuntime>.fromOpaque(context).takeUnretainedValue().network
                    .perform(id: id, meta: Data(bytes: meta, count: metaLength), body: requestBody)
            },
            fetch_cancel: { context, id in
                guard let context else { return }
                Unmanaged<ExtensionRuntime>.fromOpaque(context).takeUnretainedValue().network.cancel(id: id)
            }
        )
        try await Task.detached(priority: .userInitiated) {
            var cOptions = options.map { strdup($0) }
            defer { cOptions.forEach { free($0) } }
            let errorCapacity = 1024
            var error = [CChar](repeating: 0, count: errorCapacity)
            let result: Int32 = cOptions.withUnsafeMutableBufferPointer { buffer in
                buffer.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buffer.count) { pointer in
                    config.withUnsafeBytes { raw in
                        bm_jvm_start(pointer, Int32(buffer.count), raw.bindMemory(to: UInt8.self).baseAddress, raw.count,
                                     callbacks, &error, errorCapacity)
                    }
                }
            }
            if result != 0 {
                throw RuntimeError.startFailed(error.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
            }
        }.value
        lock.withLock { started = true }
    }

    /// Sends a request to the host and returns its reply (the whole JSON-RPC response).
    func call(_ method: String, params: [String: Any] = [:]) async throws -> Data {
        try await send(method: method, params: try JSONSerialization.data(withJSONObject: params))
    }

    /// ExtensionTransport: sends `method` with `params` (JSON) and returns the whole response.
    func send(method: String, params: Data) async throws -> Data {
        guard isRunning else { throw RuntimeError.notRunning }
        let id: Int64 = lock.withLock {
            let id = nextRequest
            nextRequest += 1
            return id
        }
        // {"id":…,"method":…} with the params added before its closing brace.
        var request = try JSONSerialization.data(withJSONObject: ["id": String(id), "method": method])
        request.removeLast()
        request.append(contentsOf: Array(#","params":"#.utf8))
        request.append(params.isEmpty ? Data("{}".utf8) : params)
        request.append(UInt8(ascii: "}"))
        return try await withCheckedThrowingContinuation { continuation in
            lock.withLock { waiting[id] = continuation }
            let queued = request.withUnsafeBytes { raw in
                bm_jvm_call(id, raw.bindMemory(to: UInt8.self).baseAddress, raw.count)
            }
            if queued != 0 {
                let pending = lock.withLock { waiting.removeValue(forKey: id) }
                pending?.resume(throwing: RuntimeError.notRunning)
            }
        }
    }

    private func completed(_ requestId: Int64, _ reply: Data) {
        let continuation = lock.withLock { waiting.removeValue(forKey: requestId) }
        continuation?.resume(returning: reply)
    }

    /// An event of the host: posted for the screens. A Cloudflare challenge on the JVM's own network path
    /// (`net.challengeRequired`) is answered at once as not solved: Bookmania has no challenge solver yet, and the host
    /// would otherwise wait for one.
    private func emitted(_ event: Data) {
        struct Challenge: Decodable {
            struct Info: Decodable { var challengeId: String }
            var event: String
            var data: Info?
        }
        if let challenge = try? JSONDecoder().decode(Challenge.self, from: event), challenge.event == "net.challengeRequired",
           let id = challenge.data?.challengeId {
            Task {
                _ = try? await call("net.challengeResolved",
                                    params: ["challengeId": id, "solved": false, "reason": "Not supported by Bookmania"])
            }
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .extensionHostEvent, object: nil, userInfo: ["event": event])
        }
    }
}

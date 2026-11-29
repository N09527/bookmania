import Foundation

/// Carries one JSON-RPC request to the extension host and returns its whole response (`{"id", "result"}` or
/// `{"id", "error"}`). In the app this is the embedded VM (ExtensionRuntime); tests use a fake.
public protocol ExtensionTransport: Sendable {
    func send(method: String, params: Data) async throws -> Data
}

/// The extension host's calls that Bookmania uses, typed (ExtensionProtocol.swift). A host error is thrown as
/// HostError.
public struct ExtensionHostClient: Sendable {
    public let transport: ExtensionTransport

    public init(transport: ExtensionTransport) {
        self.transport = transport
    }

    // MARK: host

    public func hello() async throws -> HostHello {
        try await call("host.hello", Empty())
    }

    public func initialize(_ params: HostInitParams) async throws {
        let _: Empty = try await call("host.init", params)
    }

    // MARK: repos

    public func repos() async throws -> [ExtensionRepo] {
        try await call("repo.list", Empty())
    }

    /// Adds a repo by the URL of its index (index.min.json) or its repo.json; the host reads it before adding it.
    public func addRepo(_ url: String) async throws -> ExtensionRepo {
        try await call("repo.add", URLParams(url: url))
    }

    public func removeRepo(_ indexUrl: String) async throws {
        let _: Empty = try await call("repo.remove", URLParams(url: indexUrl))
    }

    public func setRepoEnabled(_ indexUrl: String, _ enabled: Bool) async throws -> ExtensionRepo {
        try await call("repo.setEnabled", RepoEnabledParams(url: indexUrl, enabled: enabled))
    }

    /// Downloads every repo's index again.
    public func refreshRepos() async throws -> RepoRefreshResult {
        try await call("repo.refresh", Empty())
    }

    // MARK: extensions

    public func availableExtensions(lang: String? = nil, includeNsfw: Bool = true) async throws -> [AvailableExtension] {
        try await call("ext.listAvailable", ListAvailableParams(lang: lang, includeNsfw: includeNsfw))
    }

    public func installedExtensions() async throws -> [InstalledExtension] {
        try await call("ext.listInstalled", Empty())
    }

    /// Starts installing; the host reports how it goes with `ext.progress` events for the returned job id.
    public func install(_ pkgName: String, repoIndexUrl: String?) async throws -> String {
        let job: Job = try await call("ext.install", InstallParams(pkgName: pkgName, repoIndexUrl: repoIndexUrl))
        return job.jobId
    }

    public func update(_ pkgName: String) async throws -> String {
        let job: Job = try await call("ext.update", PkgParams(pkgName: pkgName))
        return job.jobId
    }

    public func uninstall(_ pkgName: String) async throws {
        let _: Empty = try await call("ext.uninstall", PkgParams(pkgName: pkgName))
    }

    /// Trusts exactly this version and signer of an installed extension, and loads its sources.
    public func trust(_ pkgName: String, versionCode: Int64, signatureHash: String) async throws -> InstalledExtension {
        try await call("ext.trust", TrustParams(pkgName: pkgName, versionCode: versionCode, signatureHash: signatureHash))
    }

    /// The path of an installed extension's icon in the host's data folder, if it has one.
    public func icon(_ pkgName: String) async throws -> String? {
        let icon: Icon = try await call("ext.icon", PkgParams(pkgName: pkgName))
        return icon.path
    }

    // MARK: sources

    /// The sources of the installed, trusted extensions.
    public func sources() async throws -> [ExtensionSource] {
        try await call("source.list", Empty())
    }

    // MARK: -

    /// Sends `method` with `params` and decodes the result as `Result`.
    public func call<Params: Encodable, Result: Decodable>(_ method: String, _ params: Params) async throws -> Result {
        let response = try await transport.send(method: method, params: try JSONEncoder().encode(params))
        return try Self.decodeResponse(response)
    }

    /// The result of a JSON-RPC response, or its error thrown as HostError.
    public static func decodeResponse<Result: Decodable>(_ data: Data) throws -> Result {
        if let failure = try? JSONDecoder().decode(Failure.self, from: data), let error = failure.error {
            throw error
        }
        // Calls without a result (Kotlin's Unit, `{}`).
        if Result.self == Empty.self, let empty = Empty() as? Result {
            return empty
        }
        do {
            return try JSONDecoder().decode(Success<Result>.self, from: data).result
        } catch {
            throw HostError(code: "INTERNAL", message: "The extension host's answer cannot be read: \(error)")
        }
    }

    struct Failure: Decodable { var error: HostError? }
    struct Success<Result: Decodable>: Decodable { var result: Result }

    struct Empty: Codable {}
    struct URLParams: Codable { var url: String }
    struct RepoEnabledParams: Codable { var url: String; var enabled: Bool }
    struct ListAvailableParams: Codable { var lang: String?; var includeNsfw: Bool }
    struct InstallParams: Codable { var pkgName: String; var repoIndexUrl: String? }
    struct PkgParams: Codable { var pkgName: String }
    struct TrustParams: Codable { var pkgName: String; var versionCode: Int64; var signatureHash: String }
    struct Job: Codable { var jobId: String }
    struct Icon: Codable { var path: String? }
}

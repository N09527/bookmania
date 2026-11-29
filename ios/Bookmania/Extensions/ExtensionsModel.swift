import BookmaniaCore
import Foundation

/// The repos and extensions of the extension host, for the screens of Browse › Extensions (E-2): what the repos
/// offer, what is installed, and how installs go. Bookmania adds no repo of its own: the user adds them, as on
/// Android.
@MainActor
final class ExtensionsModel: ObservableObject {
    static let shared = ExtensionsModel()

    enum State: Equatable {
        /// This build has no extension runtime.
        case notIncluded
        case idle
        case starting
        case ready
        case failed(String)
    }

    @Published private(set) var state: State
    @Published private(set) var repos: [ExtensionRepo] = []
    @Published private(set) var available: [AvailableExtension] = []
    @Published private(set) var installed: [InstalledExtension] = []
    /// The sources of the trusted extensions, kept between launches so that Browse lists them before the runtime starts.
    @Published private(set) var sources: [ExtensionSource] = ExtensionsModel.savedSources()
    /// Installs and updates in progress, by package.
    @Published private(set) var progress: [String: ExtensionProgress] = [:]
    /// The last message for the user: an error, or a toast of an extension.
    @Published var message: String?
    /// Whether a repo refresh or a list load is running.
    @Published private(set) var busy = false

    private let runtime = ExtensionRuntime.shared
    private var observer: NSObjectProtocol?

    private init() {
        state = ExtensionRuntime.shared.isIncluded ? .idle : .notIncluded
        observer = NotificationCenter.default.addObserver(forName: .extensionHostEvent, object: nil, queue: .main) { note in
            guard let data = note.userInfo?["event"] as? Data, let event = try? HostEvent.decode(data) else { return }
            MainActor.assumeIsolated { ExtensionsModel.shared.handle(event) }
        }
    }

    private var client: ExtensionHostClient { runtime.client }

    /// Starts the runtime (once) and loads the lists.
    func load() async {
        guard state != .notIncluded else { return }
        do {
            try await ready()
        } catch {
            return
        }
        await reload()
    }

    /// The runtime, started. It can still be starting when the user acts (it takes seconds in the interpreter, more
    /// on a device): every action waits for it, as the host answers only once it runs.
    private func ready() async throws {
        if state == .ready { return }
        state = .starting
        do {
            try await runtime.start()
            state = .ready
        } catch {
            state = .failed(error.localizedDescription)
            throw error
        }
    }

    /// The lists again, from the host.
    func reload() async {
        guard state == .ready else { return }
        busy = true
        defer { busy = false }
        do {
            repos = try await client.repos()
            installed = try await client.installedExtensions().sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            available = try await client.availableExtensions()
            sources = try await client.sources().sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            Self.save(sources)
        } catch {
            message = Self.describe(error)
        }
    }

    /// What can be installed: the offers of the enabled repos that are not installed, the newest of each package.
    var installable: [AvailableExtension] {
        let installedNames = Set(installed.map(\.pkgName))
        var newest: [String: AvailableExtension] = [:]
        for offer in available where !installedNames.contains(offer.pkgName) {
            if let other = newest[offer.pkgName], other.versionCode >= offer.versionCode { continue }
            newest[offer.pkgName] = offer
        }
        return newest.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: repos

    /// Adds a repo by its index URL (…/index.min.json) and loads what it offers. Returns whether it was added.
    @discardableResult
    func addRepo(_ url: String) async -> Bool {
        let address = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else { return false }
        do {
            try await ready()
            _ = try await client.addRepo(address)
            _ = try await client.refreshRepos()
            await reload()
            return true
        } catch {
            message = Self.describe(error)
            return false
        }
    }

    func removeRepo(_ repo: ExtensionRepo) async {
        await perform { try await self.client.removeRepo(repo.indexUrl) }
    }

    func setEnabled(_ repo: ExtensionRepo, _ enabled: Bool) async {
        await perform { _ = try await self.client.setRepoEnabled(repo.indexUrl, enabled) }
    }

    /// Downloads every repo's index again; names the repos that could not be read.
    func refresh() async {
        busy = true
        do {
            try await ready()
            let result = try await client.refreshRepos()
            if !result.failedRepos.isEmpty {
                message = String(format: NSLocalizedString("extensions_repos_failed", comment: ""),
                                 result.failedRepos.joined(separator: "\n"))
            }
        } catch {
            message = Self.describe(error)
        }
        busy = false
        await reload()
    }

    // MARK: extensions

    func install(_ offer: AvailableExtension) async {
        progress[offer.pkgName] = ExtensionProgress(jobId: "", pkgName: offer.pkgName, phase: .queued)
        do {
            try await ready()
            _ = try await client.install(offer.pkgName, repoIndexUrl: offer.repoIndexUrl)
        } catch {
            progress[offer.pkgName] = nil
            message = Self.describe(error)
        }
    }

    func update(_ installed: InstalledExtension) async {
        progress[installed.pkgName] = ExtensionProgress(jobId: "", pkgName: installed.pkgName, phase: .queued)
        do {
            try await ready()
            _ = try await client.update(installed.pkgName)
        } catch {
            progress[installed.pkgName] = nil
            message = Self.describe(error)
        }
    }

    func uninstall(_ installed: InstalledExtension) async {
        await perform { try await self.client.uninstall(installed.pkgName) }
    }

    /// Trusts the extension's signer for this version and loads its sources.
    func trust(_ installed: InstalledExtension) async {
        guard let signature = installed.signatureHash else { return }
        await perform {
            _ = try await self.client.trust(installed.pkgName, versionCode: installed.versionCode, signatureHash: signature)
        }
    }

    private func perform(_ action: @escaping () async throws -> Void) async {
        do {
            try await ready()
            try await action()
        } catch {
            message = Self.describe(error)
        }
        await reload()
    }

    private func handle(_ event: HostEvent) {
        switch event {
        case let .progress(update):
            guard let name = update.pkgName else { return }
            if update.phase.isFinished {
                progress[name] = nil
                if update.phase == .failed {
                    message = update.error.map { Self.describe($0) } ?? NSLocalizedString("extensions_install_failed", comment: "")
                }
                Task { await reload() }
            } else {
                progress[name] = update
            }
        case let .toast(toast):
            message = toast.text
        case .other:
            break
        }
    }

    private static let sourcesKey = "bookmania_extension_sources"

    private static func savedSources() -> [ExtensionSource] {
        guard let data = UserDefaults.standard.data(forKey: sourcesKey) else { return [] }
        return (try? JSONDecoder().decode([ExtensionSource].self, from: data)) ?? []
    }

    private static func save(_ sources: [ExtensionSource]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(sources), forKey: sourcesKey)
    }

    /// A message for an error of the host or the runtime.
    static func describe(_ error: Error) -> String {
        if let hostError = error as? HostError {
            switch hostError.code {
            case "UNTRUSTED": return NSLocalizedString("extensions_error_untrusted", comment: "")
            case "UNSUPPORTED_LIB": return NSLocalizedString("extensions_error_lib", comment: "")
            case "CLOUDFLARE": return NSLocalizedString("extensions_error_cloudflare", comment: "")
            case "NETWORK", "TIMEOUT", "HTTP":
                return String(format: NSLocalizedString("extensions_error_network", comment: ""), hostError.message)
            default: return hostError.message.isEmpty ? hostError.code : hostError.message
            }
        }
        return error.localizedDescription
    }
}

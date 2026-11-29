import Foundation

// The JSON-RPC protocol of the Oneechan runtime's extension host (docs/extensions-and-sync/design.md, E-2), as its
// Protocol.kt defines it (protocol version 1; it only grows: fields and calls are added, never changed or removed).
// Only what Bookmania uses is here. Source ids are 64-bit and always JSON strings. Unknown fields are ignored and
// unknown enum values decode as `.unknown`, so a newer host still works.

/// `host.hello`.
public struct HostHello: Codable, Sendable, Equatable {
    public var protocolVersion: Int
    public var hostVersion: String
    public var libVersionMin: Double
    public var libVersionMax: Double
    public var jvm: String
    public var capabilities: [String]
    /// What runs extension code: `js` (javascriptcore or rhino), `graphics` (native or awt), `webview`.
    public var engines: [String: String]

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        protocolVersion = try c.decode(Int.self, forKey: .protocolVersion)
        hostVersion = try c.decode(String.self, forKey: .hostVersion)
        libVersionMin = try c.decode(Double.self, forKey: .libVersionMin)
        libVersionMax = try c.decode(Double.self, forKey: .libVersionMax)
        jvm = try c.decode(String.self, forKey: .jvm)
        capabilities = try c.decodeIfPresent([String].self, forKey: .capabilities) ?? []
        engines = try c.decodeIfPresent([String: String].self, forKey: .engines) ?? [:]
    }
}

/// `host.init`. `nativeNet`: the app performs the extensions' HTTP requests (`net.fetch`, see ExtensionFetch).
public struct HostInitParams: Codable, Sendable, Equatable {
    public var userAgent: String?
    public var nativeNet: Bool?
    /// Whether the app runs extension WebViews (`webview.*`); Bookmania does not.
    public var webView: Bool?

    public init(userAgent: String? = nil, nativeNet: Bool? = nil, webView: Bool? = nil) {
        self.userAgent = userAgent
        self.nativeNet = nativeNet
        self.webView = webView
    }
}

/// An error the host answers with (`RpcErrorDto`), or one the app gives the host (`net.fetchResult`).
public struct HostError: Codable, Sendable, Equatable, Error, CustomStringConvertible {
    /// One of the host's ErrorCode names: INVALID_PARAMS, METHOD_NOT_FOUND, SOURCE_NOT_FOUND, NOT_INSTALLED,
    /// ALREADY_INSTALLED, NOT_FOUND, HTTP, NETWORK, TIMEOUT, CLOUDFLARE, SOURCE_EXCEPTION, UNSUPPORTED_LIB,
    /// INVALID_EXTENSION, UNTRUSTED, DEX2JAR_FAILED, FILTER_MISMATCH, CANCELLED, INTERNAL. Kept as text: a newer host
    /// can have more, and the host rejects a code it does not know.
    public var code: String
    public var message: String
    public var retryable: Bool
    public var httpStatus: Int?
    public var url: String?
    public var sourceId: String?
    /// A trimmed stack trace, for extension and internal failures.
    public var stack: String?

    public init(code: String, message: String, retryable: Bool = false, httpStatus: Int? = nil, url: String? = nil,
                sourceId: String? = nil, stack: String? = nil) {
        self.code = code
        self.message = message
        self.retryable = retryable
        self.httpStatus = httpStatus
        self.url = url
        self.sourceId = sourceId
        self.stack = stack
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = try c.decode(String.self, forKey: .code)
        message = try c.decodeIfPresent(String.self, forKey: .message) ?? ""
        retryable = try c.decodeIfPresent(Bool.self, forKey: .retryable) ?? false
        httpStatus = try c.decodeIfPresent(Int.self, forKey: .httpStatus)
        url = try c.decodeIfPresent(String.self, forKey: .url)
        sourceId = try c.decodeIfPresent(String.self, forKey: .sourceId)
        stack = try c.decodeIfPresent(String.self, forKey: .stack)
    }

    public var description: String { message.isEmpty ? code : message }
}

/// A repo (`RepoDto`): its index URL identifies it.
public struct ExtensionRepo: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var indexUrl: String
    public var name: String
    public var badgeLabel: String
    public var signingKeyFingerprint: String
    public var website: String
    public var discord: String?
    public var isLegacy: Bool
    /// A disabled repo's extensions are not offered or checked for updates; installed ones keep working.
    public var enabled: Bool

    public var id: String { indexUrl }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        indexUrl = try c.decode(String.self, forKey: .indexUrl)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? indexUrl
        badgeLabel = try c.decodeIfPresent(String.self, forKey: .badgeLabel) ?? ""
        signingKeyFingerprint = try c.decodeIfPresent(String.self, forKey: .signingKeyFingerprint) ?? ""
        website = try c.decodeIfPresent(String.self, forKey: .website) ?? ""
        discord = try c.decodeIfPresent(String.self, forKey: .discord)
        isLegacy = try c.decodeIfPresent(Bool.self, forKey: .isLegacy) ?? false
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

/// `repo.refresh`.
public struct RepoRefreshResult: Codable, Sendable, Equatable {
    public var repos: [ExtensionRepo]
    public var extensionCount: Int
    public var failedRepos: [String]
}

public enum ContentWarning: String, Codable, Sendable, Equatable {
    case safe = "SAFE", mixed = "MIXED", nsfw = "NSFW", unknown

    public init(from decoder: Decoder) throws {
        self = ContentWarning(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }
}

/// A source an available extension offers.
public struct AvailableSource: Codable, Sendable, Equatable, Hashable {
    public var id: String
    public var name: String
    public var lang: String
    public var homeUrl: String?
}

/// An extension a repo offers (`AvailableExtensionDto`).
public struct AvailableExtension: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var pkgName: String
    public var name: String
    public var versionName: String
    public var versionCode: Int64
    public var libVersion: String
    public var lang: String
    public var contentWarning: ContentWarning
    public var repoIndexUrl: String
    public var apkUrl: String
    public var jarUrl: String?
    public var iconUrl: String
    public var sources: [AvailableSource]

    public var id: String { "\(repoIndexUrl) \(pkgName)" }
}

/// A source of an installed extension (`SourceDto`).
public struct ExtensionSource: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var id: String
    public var name: String
    public var lang: String
    public var pkgName: String
    public var baseUrl: String?
    public var supportsLatest: Bool
    public var isConfigurable: Bool
    public var contentWarning: ContentWarning
    public var versionId: Int?
}

/// An installed extension (`InstalledExtensionDto`). Its sources are loaded only once it is trusted.
public struct InstalledExtension: Codable, Sendable, Equatable, Identifiable, Hashable {
    public var pkgName: String
    public var name: String
    public var versionName: String
    public var versionCode: Int64
    public var libVersion: String
    public var lang: String
    public var contentWarning: ContentWarning
    public var repoIndexUrl: String?
    public var signatureHash: String?
    public var isTrusted: Bool
    public var hasUpdate: Bool
    public var isObsolete: Bool
    /// The extension's icon, a file in the host's data folder.
    public var iconPath: String?
    public var sources: [ExtensionSource]

    public var id: String { pkgName }
}

public enum InstallPhase: String, Codable, Sendable, Equatable {
    case queued = "QUEUED", download = "DOWNLOAD", verify = "VERIFY", convert = "CONVERT", load = "LOAD"
    case done = "DONE", failed = "FAILED", unknown

    public init(from decoder: Decoder) throws {
        self = InstallPhase(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
    }

    public var isFinished: Bool { self == .done || self == .failed }
}

/// Event `ext.progress`: how an install or update (`jobId`) goes. When it is done, `extension` is the result.
public struct ExtensionProgress: Codable, Sendable, Equatable {
    public var jobId: String
    public var pkgName: String?
    public var phase: InstallPhase
    public var fraction: Double?
    public var error: HostError?
    public var `extension`: InstalledExtension?

    public init(jobId: String, pkgName: String?, phase: InstallPhase, fraction: Double? = nil, error: HostError? = nil,
                `extension`: InstalledExtension? = nil) {
        self.jobId = jobId
        self.pkgName = pkgName
        self.phase = phase
        self.fraction = fraction
        self.error = error
        self.extension = `extension`
    }
}

/// Event `host.toast`: an extension showed an Android toast.
public struct HostToast: Codable, Sendable, Equatable {
    public var text: String
    public var long: Bool

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        long = try c.decodeIfPresent(Bool.self, forKey: .long) ?? false
    }
}

/// An event of the host: `{"event": name, "data": ...}`.
public enum HostEvent: Sendable, Equatable {
    case progress(ExtensionProgress)
    case toast(HostToast)
    /// Any other event, by name (the host has more, for features Bookmania does not use).
    case other(String)

    public static func decode(_ data: Data) throws -> HostEvent {
        struct Name: Decodable { var event: String }
        struct Envelope<T: Decodable>: Decodable { var data: T }
        let decoder = JSONDecoder()
        switch try decoder.decode(Name.self, from: data).event {
        case "ext.progress": return .progress(try decoder.decode(Envelope<ExtensionProgress>.self, from: data).data)
        case "host.toast": return .toast(try decoder.decode(Envelope<HostToast>.self, from: data).data)
        case let name: return .other(name)
        }
    }
}

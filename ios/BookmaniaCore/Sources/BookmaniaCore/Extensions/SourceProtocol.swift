import Foundation

// The source calls of the extension host's protocol (E-3, E-4): works, chapters, pages and images of a source, and its
// search filters. As ExtensionProtocol.swift, only what Bookmania uses, decoded leniently.

/// Any JSON value, kept as it is: a work's `memo` (data an extension keeps with a work, handed back with every call
/// about it) and filter states the app does not change.
public enum JSONValue: Codable, Sendable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let value = try? c.decode(Bool.self) { self = .bool(value) }
        else if let value = try? c.decode(Double.self) { self = .number(value) }
        else if let value = try? c.decode(String.self) { self = .string(value) }
        else if let value = try? c.decode([JSONValue].self) { self = .array(value) }
        else { self = .object(try c.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case let .bool(value): try c.encode(value)
        case let .number(value):
            // Whole numbers as integers (64-bit ids, counts), so they are written as they were read.
            if value.rounded() == value, abs(value) < 9.0e15 { try c.encode(Int64(value)) } else { try c.encode(value) }
        case let .string(value): try c.encode(value)
        case let .array(value): try c.encode(value)
        case let .object(value): try c.encode(value)
        }
    }
}

/// A work of a source (`MangaDto`). `url` identifies it within its source.
public struct SourceManga: Codable, Sendable, Hashable, Identifiable {
    public var url: String
    public var title: String
    public var artist: String?
    public var author: String?
    public var description: String?
    /// Comma-separated genres.
    public var genre: String?
    /// 0 unknown, 1 ongoing, 2 completed, 3 licensed, 4 publishing finished, 5 cancelled, 6 on hiatus (SManga).
    public var status: Int
    public var thumbnailUrl: String?
    public var updateStrategy: String
    /// Whether the details are loaded (source.mangaUpdate) or only what a list showed.
    public var initialized: Bool
    public var memo: [String: JSONValue]

    public var id: String { url }

    public init(url: String, title: String, artist: String? = nil, author: String? = nil, description: String? = nil,
                genre: String? = nil, status: Int = 0, thumbnailUrl: String? = nil, updateStrategy: String = "ALWAYS_UPDATE",
                initialized: Bool = false, memo: [String: JSONValue] = [:]) {
        self.url = url
        self.title = title
        self.artist = artist
        self.author = author
        self.description = description
        self.genre = genre
        self.status = status
        self.thumbnailUrl = thumbnailUrl
        self.updateStrategy = updateStrategy
        self.initialized = initialized
        self.memo = memo
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        artist = try c.decodeIfPresent(String.self, forKey: .artist)
        author = try c.decodeIfPresent(String.self, forKey: .author)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        genre = try c.decodeIfPresent(String.self, forKey: .genre)
        status = try c.decodeIfPresent(Int.self, forKey: .status) ?? 0
        thumbnailUrl = try c.decodeIfPresent(String.self, forKey: .thumbnailUrl)
        updateStrategy = try c.decodeIfPresent(String.self, forKey: .updateStrategy) ?? "ALWAYS_UPDATE"
        initialized = try c.decodeIfPresent(Bool.self, forKey: .initialized) ?? false
        memo = try c.decodeIfPresent([String: JSONValue].self, forKey: .memo) ?? [:]
    }

    /// This work with the details a source gave (`source.mangaUpdate`), keeping what it did not give (a source's
    /// details often have no url or cover).
    public func updated(with details: SourceManga) -> SourceManga {
        var merged = self
        merged.title = details.title.isEmpty ? title : details.title
        merged.artist = details.artist ?? artist
        merged.author = details.author ?? author
        merged.description = details.description ?? description
        merged.genre = details.genre ?? genre
        merged.status = details.status
        merged.thumbnailUrl = details.thumbnailUrl ?? thumbnailUrl
        merged.updateStrategy = details.updateStrategy
        merged.initialized = true
        merged.memo = memo.merging(details.memo) { _, new in new }
        return merged
    }
}

/// A chapter of a work (`ChapterDto`). `url` identifies it within its source.
public struct SourceChapter: Codable, Sendable, Hashable, Identifiable {
    public var url: String
    public var name: String
    /// Milliseconds since 1970; 0 when unknown.
    public var dateUpload: Int64
    /// -1 when unknown.
    public var chapterNumber: Double
    public var scanlator: String?
    public var memo: [String: JSONValue]

    public var id: String { url }

    public init(url: String, name: String, dateUpload: Int64 = 0, chapterNumber: Double = -1, scanlator: String? = nil,
                memo: [String: JSONValue] = [:]) {
        self.url = url
        self.name = name
        self.dateUpload = dateUpload
        self.chapterNumber = chapterNumber
        self.scanlator = scanlator
        self.memo = memo
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        url = try c.decode(String.self, forKey: .url)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        dateUpload = try c.decodeIfPresent(Int64.self, forKey: .dateUpload) ?? 0
        chapterNumber = try c.decodeIfPresent(Double.self, forKey: .chapterNumber) ?? -1
        scanlator = try c.decodeIfPresent(String.self, forKey: .scanlator)
        memo = try c.decodeIfPresent([String: JSONValue].self, forKey: .memo) ?? [:]
    }
}

/// A page of a chapter (`PageDto`): its image URL, or a page URL whose image URL the source finds (source.imageUrl).
public struct SourcePage: Codable, Sendable, Hashable, Identifiable {
    public var index: Int
    public var url: String
    public var imageUrl: String?

    public var id: Int { index }

    public init(index: Int, url: String = "", imageUrl: String? = nil) {
        self.index = index
        self.url = url
        self.imageUrl = imageUrl
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        index = try c.decode(Int.self, forKey: .index)
        url = try c.decodeIfPresent(String.self, forKey: .url) ?? ""
        imageUrl = try c.decodeIfPresent(String.self, forKey: .imageUrl)
    }
}

/// A page of a source's list (`MangasPageDto`).
public struct MangasPage: Codable, Sendable, Equatable {
    public var mangas: [SourceManga]
    public var hasNextPage: Bool
}

/// `source.mangaUpdate`: a work's details and its chapters, newest first as sources list them.
public struct MangaUpdate: Codable, Sendable, Equatable {
    public var manga: SourceManga
    public var chapters: [SourceChapter]
}

/// An image the host downloaded with the source's client into its cache (`ImageFileDto`).
public struct ImageFile: Codable, Sendable, Equatable {
    public var path: String
    public var mimeType: String?
    public var size: Int64
}

/// A search filter of a source (`FilterDto`, a tree as Tachiyomi's Filter). The app shows them and changes their
/// state; the host gets the list back with the search.
public indirect enum SourceFilter: Codable, Sendable, Hashable {
    case header(name: String)
    case separator(name: String)
    case select(name: String, values: [String], state: Int)
    case text(name: String, state: String)
    case checkbox(name: String, state: Bool)
    /// 0 ignored, 1 included, 2 excluded.
    case tristate(name: String, state: Int)
    case group(name: String, state: [SourceFilter])
    case sort(name: String, values: [String], state: SortSelection?)
    /// A kind this version does not know, handed back as it came.
    case unknown(JSONValue)

    public struct SortSelection: Codable, Sendable, Hashable {
        public var index: Int
        public var ascending: Bool

        public init(index: Int, ascending: Bool) {
            self.index = index
            self.ascending = ascending
        }
    }

    private enum Keys: String, CodingKey { case type, name, values, state }

    public var name: String {
        switch self {
        case let .header(name), let .separator(name), let .select(name, _, _), let .text(name, _), let .checkbox(name, _),
             let .tristate(name, _), let .group(name, _), let .sort(name, _, _):
            return name
        case .unknown:
            return ""
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        switch try c.decodeIfPresent(String.self, forKey: .type) {
        case "header": self = .header(name: name)
        case "separator": self = .separator(name: name)
        case "select":
            self = .select(name: name, values: try c.decodeIfPresent([String].self, forKey: .values) ?? [],
                           state: try c.decodeIfPresent(Int.self, forKey: .state) ?? 0)
        case "text": self = .text(name: name, state: try c.decodeIfPresent(String.self, forKey: .state) ?? "")
        case "checkbox": self = .checkbox(name: name, state: try c.decodeIfPresent(Bool.self, forKey: .state) ?? false)
        case "tristate": self = .tristate(name: name, state: try c.decodeIfPresent(Int.self, forKey: .state) ?? 0)
        case "group": self = .group(name: name, state: try c.decodeIfPresent([SourceFilter].self, forKey: .state) ?? [])
        case "sort":
            self = .sort(name: name, values: try c.decodeIfPresent([String].self, forKey: .values) ?? [],
                         state: try c.decodeIfPresent(SortSelection.self, forKey: .state))
        default: self = .unknown(try JSONValue(from: decoder))
        }
    }

    public func encode(to encoder: Encoder) throws {
        if case let .unknown(value) = self {
            try value.encode(to: encoder)
            return
        }
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(name, forKey: .name)
        switch self {
        case .header: try c.encode("header", forKey: .type)
        case .separator: try c.encode("separator", forKey: .type)
        case let .select(_, values, state):
            try c.encode("select", forKey: .type)
            try c.encode(values, forKey: .values)
            try c.encode(state, forKey: .state)
        case let .text(_, state):
            try c.encode("text", forKey: .type)
            try c.encode(state, forKey: .state)
        case let .checkbox(_, state):
            try c.encode("checkbox", forKey: .type)
            try c.encode(state, forKey: .state)
        case let .tristate(_, state):
            try c.encode("tristate", forKey: .type)
            try c.encode(state, forKey: .state)
        case let .group(_, state):
            try c.encode("group", forKey: .type)
            try c.encode(state, forKey: .state)
        case let .sort(_, values, state):
            try c.encode("sort", forKey: .type)
            try c.encode(values, forKey: .values)
            try c.encodeIfPresent(state, forKey: .state)
        case .unknown:
            break
        }
    }
}

extension ExtensionHostClient {
    public func popular(_ sourceId: String, page: Int) async throws -> MangasPage {
        try await call("source.popular", BrowseParams(sourceId: sourceId, page: page))
    }

    public func latest(_ sourceId: String, page: Int) async throws -> MangasPage {
        try await call("source.latest", BrowseParams(sourceId: sourceId, page: page))
    }

    /// A search with `query` and, when given, the source's filters as the user set them.
    public func search(_ sourceId: String, page: Int, query: String, filters: [SourceFilter]? = nil) async throws -> MangasPage {
        try await call("source.search", SearchParams(sourceId: sourceId, page: page, query: query, filters: filters))
    }

    /// The source's search filters as they start.
    public func filters(_ sourceId: String) async throws -> [SourceFilter] {
        try await call("source.filters", SourceParams(sourceId: sourceId))
    }

    /// A work's details and chapters (`chapters`: the ones the app has, which some sources update).
    public func mangaUpdate(_ sourceId: String, manga: SourceManga, chapters: [SourceChapter] = [],
                            details: Bool = true, chapterList: Bool = true) async throws -> MangaUpdate {
        try await call("source.mangaUpdate", MangaUpdateParams(sourceId: sourceId, manga: manga, chapters: chapters,
                                                                fetchDetails: details, fetchChapters: chapterList))
    }

    public func pages(_ sourceId: String, chapter: SourceChapter) async throws -> [SourcePage] {
        try await call("source.pages", ChapterParams(sourceId: sourceId, chapter: chapter))
    }

    /// Downloads a page's image with the source's client (its headers, cookies, interceptors) into the host's cache.
    public func fetchImage(_ sourceId: String, page: SourcePage) async throws -> ImageFile {
        try await call("source.fetchImage", PageParams(sourceId: sourceId, page: page))
    }

    /// Downloads a work's cover the same way.
    public func fetchCover(_ sourceId: String, url: String) async throws -> ImageFile {
        try await call("source.fetchCover", CoverParams(sourceId: sourceId, url: url))
    }

    /// The web address of a work, for opening it in the browser.
    public func mangaWebURL(_ sourceId: String, manga: SourceManga) async throws -> String {
        let url: URLResult = try await call("source.mangaUrl", MangaParams(sourceId: sourceId, manga: manga))
        return url.url
    }

    struct BrowseParams: Codable { var sourceId: String; var page: Int }
    struct SearchParams: Codable { var sourceId: String; var page: Int; var query: String; var filters: [SourceFilter]? }
    struct SourceParams: Codable { var sourceId: String }
    struct MangaUpdateParams: Codable {
        var sourceId: String
        var manga: SourceManga
        var chapters: [SourceChapter]
        var fetchDetails: Bool
        var fetchChapters: Bool
    }
    struct ChapterParams: Codable { var sourceId: String; var chapter: SourceChapter }
    struct PageParams: Codable { var sourceId: String; var page: SourcePage }
    struct CoverParams: Codable { var sourceId: String; var url: String }
    struct MangaParams: Codable { var sourceId: String; var manga: SourceManga }
    struct URLResult: Codable { var url: String }
}

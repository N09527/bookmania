import Foundation

/// Reading progress shared with Readify through its own sync file, `sync_state.json`
/// (docs/extensions-and-sync/readify.md), as Android's core/sync Readify.kt; both test suites read the files under
/// core/sync/src/test/resources/fixtures/readify.
public enum Readify {
    public static let stateFile = "sync_state.json"
    public static let schema = 1

    /// The formats both apps read.
    public static let formats: Set<String> = ["epub", "mobi", "azw3", "cbz", "zip"]

    /// Readify's contentHash of the file (AppRepository.computeFastFingerprint): SHA-256 of the length in decimal, the
    /// first 64 KiB and the last 64 KiB at most, in hexadecimal, its first 24 characters.
    public static func fingerprint(of url: URL, length: Int64) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        // At most 128 KiB and the length: hashed in one piece.
        var message = [UInt8](String(length).utf8)
        let chunk: Int64 = 64 * 1024
        if length > 0 { message += [UInt8](try handle.read(upToCount: Int(min(chunk, length))) ?? Data()) }
        if length > chunk {
            let tail = min(chunk, length - chunk)
            try handle.seek(toOffset: UInt64(length - tail))
            message += [UInt8](try handle.read(upToCount: Int(tail)) ?? Data())
        }
        return String(SHA256.hash(message).map { String(format: "%02x", $0) }.joined().prefix(24))
    }
}

/// A JSON value as read, written back as it was (Readify's file keeps fields Bookmania does not know).
public enum ReadifyJSON: Codable, Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([ReadifyJSON])
    case object([String: ReadifyJSON])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? c.decode(Int64.self) {
            self = .int(i)
        } else if let d = try? c.decode(Double.self) {
            self = .double(d)
        } else if let s = try? c.decode(String.self) {
            self = .string(s)
        } else if let a = try? c.decode([ReadifyJSON].self) {
            self = .array(a)
        } else {
            self = .object(try c.decode([String: ReadifyJSON].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case let .bool(b): try c.encode(b)
        case let .int(i): try c.encode(i)
        case let .double(d): try c.encode(d)
        case let .string(s): try c.encode(s)
        case let .array(a): try c.encode(a)
        case let .object(o): try c.encode(o)
        }
    }

    var object: [String: ReadifyJSON]? { if case let .object(o) = self { return o } else { return nil } }

    /// As org.json's optString, optLong, optDouble, optBoolean read it.
    var text: String? {
        switch self {
        case let .string(s): return s
        case let .int(i): return String(i)
        case let .double(d): return String(d)
        case let .bool(b): return b ? "true" : "false"
        default: return nil
        }
    }

    var long: Int64? {
        switch self {
        case let .int(i): return i
        case let .double(d): return d.isFinite ? Int64(d) : nil
        case let .string(s): return Int64(s)
        default: return nil
        }
    }

    var number: Double? {
        switch self {
        case let .int(i): return Double(i)
        case let .double(d): return d
        case let .string(s): return Double(s)
        default: return nil
        }
    }

    var boolean: Bool? {
        switch self {
        case let .bool(b): return b
        case let .string(s): return s == "true" ? true : (s == "false" ? false : nil)
        default: return nil
        }
    }
}

/// A book of Readify's sync file: the fields the progress exchange reads (Readify's names and defaults).
public struct ReadifyRecord: Equatable, Sendable {
    /// Its place in the file's `books`.
    public var index: Int
    public var id: String
    public var format: String
    public var contentType: String
    public var sourceFileName: String
    public var fileSizeBytes: Int64
    public var contentHash: String
    public var lastChapterIndex: Int
    public var lastCharOffset: Int
    public var lastPageIndex: Int
    public var lastReadTime: Int64
    public var readingProgress: Double
    public var isRead: Bool
    public var hasStartedReading: Bool
}

/// Readify's `sync_state.json` as read, written back with only some fields of some books changed: everything else,
/// fields Bookmania does not know included, stays as it was.
public struct ReadifyState: Sendable {
    private let root: [String: ReadifyJSON]
    public let records: [ReadifyRecord]

    public init(_ data: Data) throws {
        guard let root = (try? JSONDecoder().decode(ReadifyJSON.self, from: data))?.object else {
            throw SyncError(.format, "\(Readify.stateFile) is not a JSON object")
        }
        let schema = root["schemaVersion"]?.long
        guard schema == Int64(Readify.schema) else {
            throw SyncError(.format, "\(Readify.stateFile) has schemaVersion \(schema.map(String.init) ?? "none"), not \(Readify.schema)")
        }
        self.root = root
        var records: [ReadifyRecord] = []
        if case let .array(books)? = root["books"] {
            for (i, element) in books.enumerated() {
                guard let o = element.object else { continue }
                func text(_ key: String, _ fallback: String = "") -> String {
                    if case .null? = o[key] { return fallback }
                    return o[key]?.text ?? fallback
                }
                let id = text("id").trimmingCharacters(in: .whitespacesAndNewlines)
                if id.isEmpty { continue }
                records.append(ReadifyRecord(
                    index: i,
                    id: id,
                    format: text("format", "TXT"),
                    contentType: text("contentType", "TEXT"),
                    sourceFileName: text("sourceFileName"),
                    fileSizeBytes: o["fileSizeBytes"]?.long ?? 0,
                    contentHash: text("contentHash"),
                    lastChapterIndex: max(0, Int(o["lastChapterIndex"]?.long ?? 0)),
                    lastCharOffset: max(0, Int(o["lastCharOffset"]?.long ?? 0)),
                    lastPageIndex: max(0, Int(o["lastPageIndex"]?.long ?? 0)),
                    lastReadTime: o["lastReadTime"]?.long ?? 0,
                    readingProgress: min(max(o["readingProgress"]?.number ?? 0, 0), 1),
                    isRead: o["isRead"]?.boolean ?? false,
                    hasStartedReading: o["hasStartedReading"]?.boolean ?? false
                ))
            }
        }
        self.records = records
    }

    /// The file with `patches` (book index → fields to set) applied and `updatedAtMs` set to `now`.
    public func write(_ patches: [Int: [String: ReadifyJSON]], now: Int64) throws -> Data {
        var out = root
        if case let .array(books)? = root["books"] {
            out["books"] = .array(books.enumerated().map { i, element in
                guard let patch = patches[i], var o = element.object else { return element }
                for (k, v) in patch { o[k] = v }
                return .object(o)
            })
        }
        out["updatedAtMs"] = .int(now)
        return try JSONEncoder().encode(ReadifyJSON.object(out))
    }
}

/// A text book's spine (document paths) and the non-whitespace characters of each document (BookStats.charCounts).
public struct ReadifyText: Equatable, Sendable {
    public var hrefs: [String]
    public var counts: [Int]

    public init(hrefs: [String], counts: [Int]) {
        self.hrefs = hrefs
        self.counts = counts
    }
}

/// A position as Readify keeps it: its chapter (of the documents with text) and character, and the whole-book fraction.
public struct ReadifyPosition: Equatable, Sendable {
    public var chapterIndex: Int
    public var charOffset: Int
    public var progress: Double
}

/// Text positions between Readify and Bookmania's locator (EbookLocator, backups' field 20101), approximately, as
/// Android's ReadifyPositions (readify.md section 2.4).
public enum ReadifyPositions {
    /// Bookmania's locator (JSON) for Readify's position: with `chapterIndex` (EPUB) the chapter is Readify's and the
    /// place in it the nearer of what `progress` and `charOffset` say; without it (MOBI, AZW3) only `progress`.
    public static func locator(_ text: ReadifyText, chapterIndex: Int?, charOffset: Int, progress: Double, chapterPage: Int?, updatedAt: Int64) -> String? {
        let counts = text.counts
        let sum = counts.reduce(0, +)
        guard sum > 0 else { return nil }
        let spines = counts.indices.filter { counts[$0] > 0 }
        let target = min(max(progress, 0), 1) * Double(sum)
        var spine = spines.last!
        var within = 1.0
        var before = 0
        for i in counts.indices {
            if counts[i] > 0 && Double(before + counts[i]) > target {
                spine = i
                within = (target - Double(before)) / Double(counts[i])
                break
            }
            before += counts[i]
        }
        if let chapterIndex, spines.indices.contains(chapterIndex) {
            let chapterSpine = spines[chapterIndex]
            if chapterSpine != spine {
                within = chapterSpine > spine ? 0 : 1
                spine = chapterSpine
            }
            within = min(within, Double(charOffset) / Double(counts[spine]))
        }
        within = min(max(within, 0), 1)
        let total = min(max((Double(counts[..<spine].reduce(0, +)) + within * Double(counts[spine])) / Double(sum), 0), 1)
        var o: [String: ReadifyJSON] = [
            "spine": .int(Int64(spine)),
            "href": .string(spine < text.hrefs.count ? text.hrefs[spine] : ""),
            "progression": .double(within),
            "total": .double(total),
            "updatedAt": .int(updatedAt),
            "version": .int(1),
        ]
        if let chapterPage { o["chapterPage"] = .int(Int64(chapterPage)) }
        guard let data = try? JSONEncoder().encode(ReadifyJSON.object(o)) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Readify's position for Bookmania's `locator`: the chapter of its document (the next one with text when it has
    /// none), the character in it, and the whole-book fraction.
    public static func readify(_ text: ReadifyText, locator: String) -> ReadifyPosition? {
        guard let o = (try? JSONDecoder().decode(ReadifyJSON.self, from: Data(locator.utf8)))?.object else { return nil }
        let counts = text.counts
        let sum = counts.reduce(0, +)
        guard sum > 0, !counts.isEmpty, var spine = o["spine"]?.long.map({ Int($0) }) else { return nil }
        if case let .string(href)? = o["href"], spine >= text.hrefs.count || text.hrefs[max(spine, 0)] != href,
           let i = text.hrefs.firstIndex(of: href) {
            spine = i
        }
        spine = min(max(spine, 0), counts.count - 1)
        let progression = min(max(o["progression"]?.number ?? 0, 0), 1)
        let total = o["total"]?.number
        let spines = counts.indices.filter { counts[$0] > 0 }
        var chapter: Int
        let offset: Int
        if let c = spines.firstIndex(where: { $0 >= spine }) {
            chapter = c
            offset = spines[c] == spine ? Int((progression * Double(counts[spine])).rounded()) : 0
        } else {
            chapter = spines.count - 1
            offset = counts[spines.last!]
        }
        let progress = total ?? ((Double(counts[..<spine].reduce(0, +)) + progression * Double(counts[spine])) / Double(sum))
        return ReadifyPosition(chapterIndex: chapter, charOffset: offset, progress: min(max(progress, 0), 1))
    }
}

/// A text book's structure, for the positions; nil when the file cannot be read as one.
public protocol ReadifyBooks: AnyObject {
    func text(work: String, path: String) -> ReadifyText?
}

/// What a pair of a Readify book and a chapter last agreed on (readify.md section 2.3).
public struct ReadifyPair: Codable, Equatable, Sendable {
    /// Chapter key.
    public var chapter: String
    public var readifyTime: Int64
    /// The chapter's progress as compared (`ReadifyBridge.signature`).
    public var local: String
    public var localRead: Int64
}

public struct ReadifyBaseline: Codable, Equatable, Sendable {
    /// Readify book id → pair.
    public var pairs: [String: ReadifyPair] = [:]
    /// "folder/path|size" → contentHash.
    public var fingerprints: [String: String] = [:]

    public init(pairs: [String: ReadifyPair] = [:], fingerprints: [String: String] = [:]) {
        self.pairs = pairs
        self.fingerprints = fingerprints
    }
}

public protocol ReadifyBaselineStore: AnyObject {
    func load() -> ReadifyBaseline
    func save(_ baseline: ReadifyBaseline)
}

public struct ReadifyResult: Equatable, Sendable {
    /// Readify's file was there.
    public var found: Bool
    /// Chapters paired with a Readify book.
    public var matched = 0
    /// Chapters that took Readify's progress, and Readify books that took Bookmania's (chapter keys).
    public var toBookmania: [String] = []
    public var toReadify: [String] = []
}

/// The exchange of readify.md section 2, as Android's ReadifyBridge: one run reads Readify's file, pairs its books with
/// the local source's files of `works` (work keys), writes the newer progress each way (Readify first) and keeps what
/// the pairs agreed on. Calls must not run at the same time.
public final class ReadifyBridge {
    private enum Kind { case comic, epub, percent }
    private enum Direction { case toBookmania, toReadify, none }

    private struct LocalFile {
        var work: String
        var folder: String
        var path: String
        var size: Int64
        var chapter: String { "\(folder)/\(path)" }
        var name: String { String(path.split(separator: "/").last ?? "") }
        var ext: String { name.contains(".") ? String(name.split(separator: ".").last ?? "").lowercased() : "" }
        var cacheKey: String { "\(chapter)|\(size)" }
    }

    private static let attempts = 3
    private static let localPrefix = "0:"

    private let dav: WebDAVClient
    private let folder: [String]
    private let adapter: SyncAdapter
    private let files: SyncFileAccess
    private let books: ReadifyBooks
    private let store: ReadifyBaselineStore
    private let clock: () -> Int64

    public init(dav: WebDAVClient, folder: [String], adapter: SyncAdapter, files: SyncFileAccess, books: ReadifyBooks,
                store: ReadifyBaselineStore, clock: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }) {
        self.dav = dav
        self.folder = folder
        self.adapter = adapter
        self.files = files
        self.books = books
        self.store = store
        self.clock = clock
    }

    public func sync(works: [String]) async throws -> ReadifyResult {
        for _ in 0 ..< Self.attempts {
            if let result = try await attempt(works) { return result }
        }
        throw SyncError(.http, "\(Readify.stateFile) kept changing while it was written", status: 412)
    }

    /// The chapter's progress as the pairs compare it.
    public static func signature(_ local: Sync.ChapterValue) -> String {
        "\(local.read)|\(local.page)|\(local.left)|\(local.locator ?? "")"
    }

    private static func started(_ local: Sync.ChapterValue) -> Bool {
        local.read || local.page > 0 || local.locator != nil || local.lastRead > 0
    }

    /// A comic's pages, when the chapter has a page or pages left: the readers keep the pages left as the pages less
    /// the page's index (Android's ReaderViewModel: 1 on the last page).
    private static func pages(_ local: Sync.ChapterValue) -> Int? {
        local.page > 0 || local.left > 0 ? local.page + local.left : nil
    }

    /// One run; nil when Readify's file changed before it could be written (412).
    private func attempt(_ works: [String]) async throws -> ReadifyResult? {
        let path = folder + [Readify.stateFile]
        guard let (bytes, etag) = try await dav.getTagged(path) else { return ReadifyResult(found: false) }
        let state = try ReadifyState(bytes)
        let baseline = store.load()
        let now = clock()

        var folders: [String: String] = [:]
        for work in works where work.hasPrefix(Self.localPrefix) { folders[String(work.dropFirst(Self.localPrefix.count))] = work }
        let locals = files.list(works: Set(folders.keys))
            .compactMap { item in folders[item.work].map { LocalFile(work: $0, folder: item.work, path: item.path, size: item.size) } }
            .filter { Readify.formats.contains($0.ext) }
            .sorted { $0.chapter < $1.chapter }
        let bySize = Dictionary(grouping: locals, by: \.size)
        var fingerprints = baseline.fingerprints
        func fingerprint(_ file: LocalFile) -> String? {
            if let known = fingerprints[file.cacheKey] { return known }
            let url = files.fileURL(work: file.folder, path: file.path)
            guard let hash = try? Readify.fingerprint(of: url, length: file.size) else { return nil }
            fingerprints[file.cacheKey] = hash
            return hash
        }

        // Pairs: by the fingerprint, else by name and size; the latest of Readify's duplicates first.
        var taken = Set<String>()
        var pairs: [(ReadifyRecord, LocalFile)] = []
        for record in state.records.sorted(by: { $0.lastReadTime > $1.lastReadTime }) {
            if record.contentType == "PDF" || record.fileSizeBytes <= 0 { continue }
            let candidates = (bySize[record.fileSizeBytes] ?? []).filter { !taken.contains($0.chapter) }
            if candidates.isEmpty { continue }
            var match: LocalFile?
            if !record.contentHash.isEmpty { match = candidates.first { fingerprint($0) == record.contentHash } }
            if match == nil, !record.sourceFileName.isEmpty {
                match = candidates.first { $0.name.lowercased() == record.sourceFileName.lowercased() }
            }
            guard let match else { continue }
            taken.insert(match.chapter)
            pairs.append((record, match))
        }

        var snapshots: [String: Sync.ProgressSnapshot] = [:]
        func snapshot(_ work: String) -> Sync.ProgressSnapshot {
            if let s = snapshots[work] { return s }
            let s = adapter.progressSnapshot(work)
            snapshots[work] = s
            return s
        }
        var patches: [Int: [String: ReadifyJSON]] = [:]
        var localChanges: [String: [String: Sync.ChapterChange]] = [:]
        var toBookmania: [String] = []
        var toReadify: [String] = []
        var kept: [(ReadifyRecord, LocalFile)] = []
        for (record, file) in pairs {
            guard let kind = kind(record, file) else { continue }
            // A chapter with no progress here yet (the iOS store lists only chapters with a state) counts as unread.
            let local = snapshot(file.work).chapters[file.chapter] ?? Sync.ChapterValue()
            kept.append((record, file))
            let base = baseline.pairs[record.id].flatMap { $0.chapter == file.chapter ? $0 : nil }
            switch direction(record, local, base, now) {
            case .toBookmania:
                localChanges[file.work, default: [:]][file.chapter] = change(record, file, kind, local)
                toBookmania.append(file.chapter)
            case .toReadify:
                patches[record.index] = patch(record, file, kind, local)
                toReadify.append(file.chapter)
            case .none:
                break
            }
        }

        // Readify first: when its file changed meanwhile, nothing was done here and the run starts again.
        if !patches.isEmpty {
            let body = HTTPBody.data(try state.write(patches, now: now), contentType: "application/json; charset=utf-8")
            let tag = etag.flatMap { $0.hasPrefix("W/") ? nil : $0 }
            if try await !dav.putIfMatch(path, body, etag: tag) { return nil }
        }
        for (work, chapters) in localChanges {
            _ = adapter.applyProgress(work, Sync.ProgressChanges(chapters: chapters))
            snapshots[work] = nil
        }

        var agreed = baseline.pairs
        for (record, file) in kept {
            guard let local = snapshot(file.work).chapters[file.chapter] else { continue }
            var readifyTime = record.lastReadTime
            if case let .int(t)? = patches[record.index]?["lastReadTime"] { readifyTime = t }
            agreed[record.id] = ReadifyPair(chapter: file.chapter, readifyTime: readifyTime, local: Self.signature(local), localRead: local.lastRead)
        }
        store.save(ReadifyBaseline(pairs: agreed, fingerprints: fingerprints))
        return ReadifyResult(found: true, matched: kept.count, toBookmania: toBookmania, toReadify: toReadify)
    }

    private func direction(_ record: ReadifyRecord, _ local: Sync.ChapterValue, _ base: ReadifyPair?, _ now: Int64) -> Direction {
        func newer(_ readify: Int64, _ bookmania: Int64) -> Direction {
            readify > bookmania ? .toBookmania : (bookmania > readify ? .toReadify : .none)
        }
        guard let base else {
            // First pairing. A book Readify never opened says nothing (its time is when it was added there).
            if !record.isRead && !record.hasStartedReading { return Self.started(local) ? .toReadify : .none }
            return newer(record.lastReadTime, local.lastRead)
        }
        let readifyChanged = record.lastReadTime != base.readifyTime
        let localChanged = Self.signature(local) != base.local
        switch (readifyChanged, localChanged) {
        case (true, false): return .toBookmania
        case (false, true): return .toReadify
        case (true, true): return newer(record.lastReadTime, local.lastRead != base.localRead ? local.lastRead : now)
        default: return .none
        }
    }

    private func kind(_ record: ReadifyRecord, _ file: LocalFile) -> Kind? {
        if record.contentType == "PDF" { return nil }
        if record.contentType == "COMIC" || file.ext == "cbz" || file.ext == "zip" { return .comic }
        if file.ext == "epub" { return .epub }
        if file.ext == "mobi" || file.ext == "azw3" { return .percent }
        return nil
    }

    private func change(_ record: ReadifyRecord, _ file: LocalFile, _ kind: Kind, _ local: Sync.ChapterValue) -> Sync.ChapterChange {
        if !record.isRead && !record.hasStartedReading {
            // Marked as unread in Readify.
            return Sync.ChapterChange(progress: Sync.ProgressChange(read: false, page: 0, left: 0),
                                      position: local.locator != nil ? Sync.PositionChange(locator: nil) : nil)
        }
        let history = record.lastReadTime > local.lastRead ? Sync.HistoryPart(lastRead: record.lastReadTime, duration: local.duration) : nil
        switch kind {
        case .comic:
            let pages = Self.pages(local)
            let page = pages.map { min(record.lastPageIndex, $0 - 1) } ?? record.lastPageIndex
            let left = pages.map { $0 - page } ?? 0
            return Sync.ChapterChange(progress: Sync.ProgressChange(read: record.isRead, page: page, left: left), history: history)
        case .epub, .percent:
            let locator = books.text(work: file.folder, path: file.path).flatMap {
                ReadifyPositions.locator($0, chapterIndex: kind == .epub ? record.lastChapterIndex : nil, charOffset: record.lastCharOffset,
                                         progress: record.readingProgress, chapterPage: local.page, updatedAt: record.lastReadTime)
            }
            return Sync.ChapterChange(progress: Sync.ProgressChange(read: record.isRead, page: local.page, left: local.left),
                                      position: locator.map { Sync.PositionChange(locator: $0) }, history: history)
        }
    }

    private func patch(_ record: ReadifyRecord, _ file: LocalFile, _ kind: Kind, _ local: Sync.ChapterValue) -> [String: ReadifyJSON] {
        let time = max(local.lastRead, record.lastReadTime + 1)
        guard Self.started(local) else {
            // Marked as unread here: as Readify marks a book unread.
            return ["isRead": .bool(false), "hasStartedReading": .bool(false), "readingProgress": .double(0), "lastChapterIndex": .int(0),
                    "lastCharOffset": .int(0), "lastPageIndex": .int(0), "lastReadTime": .int(time)]
        }
        var out: [String: ReadifyJSON] = ["isRead": .bool(local.read), "hasStartedReading": .bool(true)]
        var progress: Double?
        switch kind {
        case .comic:
            out["lastPageIndex"] = .int(Int64(local.page))
            if let pages = Self.pages(local) { progress = min(1, (Double(local.page) + 1) / Double(pages)) }
        case .epub, .percent:
            if let locator = local.locator, let text = books.text(work: file.folder, path: file.path),
               let position = ReadifyPositions.readify(text, locator: locator) {
                if kind == .epub {
                    out["lastChapterIndex"] = .int(Int64(position.chapterIndex))
                    out["lastCharOffset"] = .int(Int64(position.charOffset))
                }
                progress = position.progress
            }
        }
        if local.read { progress = 1 }
        if let progress { out["readingProgress"] = .double(progress) }
        out["lastReadTime"] = .int(time)
        return out
    }
}

/// The local source's text books opened for their structure (BookOpener, BookStats), as the readers open them.
public final class LocalReadifyBooks: ReadifyBooks {
    private let files: SyncFileAccess

    public init(files: SyncFileAccess) { self.files = files }

    public func text(work: String, path: String) -> ReadifyText? {
        let url = files.fileURL(work: work, path: path)
        guard let source = try? FileSource(url: url),
              let publication = try? BookOpener.open(source, extension: url.pathExtension.lowercased()) else { return nil }
        defer { publication.close() }
        return ReadifyText(hrefs: publication.spine.map(\.href), counts: BookStats.charCounts(publication))
    }
}

/// What the exchange with Readify agreed on, in a JSON file (next to the sync's own baselines).
public final class FileReadifyBaselineStore: ReadifyBaselineStore {
    private let url: URL

    public init(url: URL) { self.url = url }

    public func load() -> ReadifyBaseline {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(ReadifyBaseline.self, from: $0) } ?? ReadifyBaseline()
    }

    public func save(_ baseline: ReadifyBaseline) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(baseline).write(to: url, options: .atomic)
    }

    /// Forgets the pairs (another Readify folder).
    public func clear() { try? FileManager.default.removeItem(at: url) }
}

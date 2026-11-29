import Foundation

/// A work of an online source that Bookmania keeps (E-5): one in the library, or one that was read. What its source
/// said about it (details, chapters) is kept with it, so the library, Recents, backups and the sync work without
/// starting the extension runtime.
public struct OnlineWork: Codable, Sendable, Equatable, Identifiable, Hashable {
    /// The source's id (a 64-bit number, in decimal), as Android and the extension host have it.
    public var sourceId: String
    public var sourceName: String
    public var manga: SourceManga
    /// As the source lists them: newest first.
    public var chapters: [SourceChapter]
    /// When the chapters were last fetched from the source (milliseconds; 0 when never).
    public var lastUpdate: Int64

    public init(sourceId: String, sourceName: String, manga: SourceManga, chapters: [SourceChapter] = [],
                lastUpdate: Int64 = 0) {
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.manga = manga
        self.chapters = chapters
        self.lastUpdate = lastUpdate
    }

    /// Its key in LibraryState.works.
    public var id: String { OnlineKeys.work(sourceId, manga.url) }

    /// The key of one of its chapters in LibraryState.chapters.
    public func chapterKey(_ chapter: SourceChapter) -> String { OnlineKeys.chapter(sourceId, chapter.url) }
}

/// The keys of online works and chapters in LibraryState, and in the sync format.
///
/// LibraryState keys local works by their folder name and local chapters by "folder/file"; neither can start with
/// "/", so online keys start with "/online/". The sync format (sync-format.md, section 2) keys a work as
/// "<source id>:<url>" (the local source is 0) and a chapter by its url.
public enum OnlineKeys {
    static let prefix = "/online/"

    /// "/online/<source id>:<work url>".
    public static func work(_ sourceId: String, _ url: String) -> String { "\(prefix)\(sourceId):\(url)" }

    /// "/online/<source id>|<chapter url>" (a different separator from works', so a chapter whose url is its work's,
    /// as for one-shots, has a key of its own).
    public static func chapter(_ sourceId: String, _ url: String) -> String { "\(prefix)\(sourceId)|\(url)" }

    public static func isOnline(_ key: String) -> Bool { key.hasPrefix(prefix) }

    /// The source id and work url of a work key, if it is an online one.
    public static func parseWork(_ key: String) -> (sourceId: String, url: String)? {
        guard key.hasPrefix(prefix) else { return nil }
        let rest = key.dropFirst(prefix.count)
        guard let colon = rest.firstIndex(of: ":"), Int64(rest[..<colon]) != nil else { return nil }
        return (String(rest[..<colon]), String(rest[rest.index(after: colon)...]))
    }

    /// The source id and chapter url of a chapter key, if it is an online one.
    public static func parseChapter(_ key: String) -> (sourceId: String, url: String)? {
        guard key.hasPrefix(prefix) else { return nil }
        let rest = key.dropFirst(prefix.count)
        guard let bar = rest.firstIndex(of: "|"), Int64(rest[..<bar]) != nil else { return nil }
        return (String(rest[..<bar]), String(rest[rest.index(after: bar)...]))
    }

    /// The sync format's key of an online work ("<source id>:<url>").
    public static func syncKey(_ sourceId: String, _ url: String) -> String { "\(sourceId):\(url)" }

    /// The source id and url of a sync work key, when it is an online source's (not 0, the local source).
    public static func parseSyncKey(_ key: String) -> (sourceId: String, url: String)? {
        guard let colon = key.firstIndex(of: ":"), let id = Int64(key[..<colon]), id != 0 else { return nil }
        return (String(key[..<colon]), String(key[key.index(after: colon)...]))
    }
}

/// The online works Bookmania keeps, in a JSON file (written whole, atomically, after each change).
public final class OnlineLibrary: @unchecked Sendable {
    private let file: URL
    private let lock = NSLock()
    private var byKey: [String: OnlineWork] = [:]
    /// Called after each change (on the thread that made it).
    public var onChange: (@Sendable () -> Void)?

    public init(file: URL) {
        self.file = file
        if let data = try? Data(contentsOf: file),
           let works = try? JSONDecoder().decode([OnlineWork].self, from: data) {
            byKey = Dictionary(works.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        }
    }

    public var works: [OnlineWork] {
        lock.lock()
        defer { lock.unlock() }
        return Array(byKey.values)
    }

    public func work(_ key: String) -> OnlineWork? {
        lock.lock()
        defer { lock.unlock() }
        return byKey[key]
    }

    /// The work of an online chapter key, and the chapter.
    public func chapter(_ key: String) -> (work: OnlineWork, chapter: SourceChapter)? {
        guard let (sourceId, url) = OnlineKeys.parseChapter(key) else { return nil }
        lock.lock()
        defer { lock.unlock() }
        for work in byKey.values where work.sourceId == sourceId {
            if let chapter = work.chapters.first(where: { $0.url == url }) { return (work, chapter) }
        }
        return nil
    }

    /// Adds the work, or replaces what is kept of it.
    public func put(_ work: OnlineWork) {
        lock.lock()
        let changed = byKey[work.id] != work
        byKey[work.id] = work
        lock.unlock()
        if changed { save() }
    }

    public func remove(_ key: String) {
        lock.lock()
        let removed = byKey.removeValue(forKey: key) != nil
        lock.unlock()
        if removed { save() }
    }

    private func save() {
        let works = self.works.sorted { $0.id < $1.id }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(works).write(to: file, options: .atomic)
        } catch {
            // Kept in memory; written again with the next change.
        }
        onChange?()
    }
}

/// Reading progress of online chapters, in LibraryState, as the comic reader keeps it for local chapters
/// (ComicProgress): the page, the pages left, read at the last page, and the reading history.
public enum OnlineProgress {
    /// The reader shows `page` (0-based) of `pageCount`: the chapter's page and pages left, read when it is the last
    /// page; and when it was read last.
    public static func save(_ store: LibraryStore, chapterKey: String, page: Int, pageCount: Int, now: Int64, incognito: Bool) {
        store.updateChapter(chapterKey) { state in
            state.lastPageRead = max(0, page)
            state.pagesLeft = max(0, pageCount - page - 1)
            if pageCount > 0 && page >= pageCount - 1 {
                state.read = true
                state.pagesLeft = 0
            }
            if !incognito { state.lastRead = now }
        }
    }

    /// How many chapters of `work` are not read.
    public static func unread(_ work: OnlineWork, in state: LibraryState) -> Int {
        work.chapters.filter { !(state.chapters[work.chapterKey($0)]?.read ?? false) }.count
    }

    /// The chapter to continue with: the oldest not read one (chapters are listed newest first), else the newest.
    public static func next(_ work: OnlineWork, in state: LibraryState) -> SourceChapter? {
        work.chapters.last { !(state.chapters[work.chapterKey($0)]?.read ?? false) } ?? work.chapters.first
    }
}

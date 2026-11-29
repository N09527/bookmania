import Foundation

/// Converts between the library state and Android's backup (BackupCreator and the restorers on Android): the works of
/// the local source (id 0), and those of online sources (E-5) with what their source said about them.
public enum BackupMapper {
    /// Android's LocalSource.ID.
    public static let localSourceId: Int64 = 0

    /// Preferences that travel in backups, with the type Android stores each with: the typesetting settings (the
    /// global ones and the per-work / per-file overrides, all strings), the readers' and the library's settings.
    public static func preferenceType(_ key: String) -> ReaderPreferences.PreferenceType? {
        if key.hasPrefix("pref_ebook_override_") { return .string }
        if EbookSettings.Key.allCases.contains(where: { EbookSettingsStore.globalKey($0) == key }) { return .string }
        if let t = ReaderPreferences.types[key] { return t }
        if let t = LibraryPreferences.types[key] { return t }
        return nil
    }

    // MARK: Creating

    /// A backup of the works in the library, and of the other works with a chapter read or begun (Android's
    /// findReadNotFavorites: read = 1 OR last_page_read != 0): their chapters, categories, history and text positions,
    /// the categories, and the preferences listed in `preferenceType`.
    public static func backup(works: [LocalWork], state: LibraryState, preferences: [String: String],
                              online: [OnlineWork] = []) -> AndroidBackup {
        var backup = AndroidBackup()
        let categories = state.categories.sorted { ($0.order, $0.id) < ($1.order, $1.id) }
        backup.categories = categories.map { BackupCategoryRecord(name: $0.name, order: $0.order, flags: $0.flags) }
        let orderById = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.order) })
        for work in works {
            let w = state.works[work.id] ?? WorkState()
            let chapterStates = work.chapters.map { state.chapters[$0.id] ?? ChapterState() }
            let read = chapterStates.contains { $0.read || $0.lastPageRead != 0 }
            guard w.favorite || read else { continue }
            var m = BackupMangaRecord(source: localSourceId, url: work.id)
            m.title = work.title
            m.artist = work.artist
            m.author = work.author
            m.description = work.description
            m.genre = work.genres
            m.status = work.status
            m.dateAdded = w.dateAdded
            m.favorite = w.favorite
            m.chapterFlags = w.chapterFlags
            m.viewerFlags = w.viewerFlags
            m.categories = w.categoryIds.compactMap { orderById[$0] }
            // Android lists local chapters with the highest number first; source order 0 is the first of that list.
            let listed = Array(work.chapters.enumerated().reversed())
            for (order, (_, chapter)) in listed.enumerated() {
                let c = state.chapters[chapter.id] ?? ChapterState()
                var record = BackupChapterRecord(url: chapter.id, name: chapter.fileTitle)
                record.read = c.read
                record.bookmark = c.bookmark
                record.lastPageRead = c.lastPageRead
                record.pagesLeft = c.pagesLeft
                record.dateFetch = c.dateFetch
                record.dateUpload = chapter.modified.map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
                record.chapterNumber = -1 // not recognised (the local source would parse the name)
                record.sourceOrder = order
                record.ebookPosition = c.position?.toJSON()
                m.chapters.append(record)
                if let lastRead = c.lastRead {
                    m.history.append(BackupHistoryRecord(url: chapter.id, lastRead: lastRead, readDuration: c.readDuration))
                }
            }
            backup.mangas.append(m)
        }
        if !backup.mangas.isEmpty { backup.sources = [(name: "Local source", id: localSourceId)] }
        for work in online.sorted(by: { $0.id < $1.id }) {
            guard let source = Int64(work.sourceId), let m = record(work, state: state, orderById: orderById) else { continue }
            backup.mangas.append(m)
            if !backup.sources.contains(where: { $0.id == source }) {
                backup.sources.append((name: work.sourceName, id: source))
            }
        }
        backup.preferences = preferences.keys.sorted().compactMap { key in
            guard let type = preferenceType(key), let text = preferences[key] else { return nil }
            switch type {
            case .string: return BackupPreferenceRecord(key: key, value: .string(text))
            case .int: return Int(text).map { BackupPreferenceRecord(key: key, value: .int($0)) }
            case .bool: return text == "true" || text == "false" ? BackupPreferenceRecord(key: key, value: .bool(text == "true")) : nil
            }
        }
        return backup
    }

    /// An online work as Android backs it up: the source's details, its chapters in the source's order (newest
    /// first, source order 0 the first), their progress and history. Nil when it is not in the library and nothing of
    /// it was read.
    static func record(_ work: OnlineWork, state: LibraryState, orderById: [Int64: Int]) -> BackupMangaRecord? {
        guard let source = Int64(work.sourceId) else { return nil }
        let w = state.works[work.id] ?? WorkState()
        let read = work.chapters.contains {
            let c = state.chapters[work.chapterKey($0)] ?? ChapterState()
            return c.read || c.lastPageRead != 0
        }
        guard w.favorite || read else { return nil }
        var m = BackupMangaRecord(source: source, url: work.manga.url)
        m.title = work.manga.title
        m.artist = work.manga.artist
        m.author = work.manga.author
        m.description = work.manga.description
        m.genre = LibraryWork.online(work).genres
        m.status = work.manga.status
        m.thumbnailUrl = work.manga.thumbnailUrl
        m.dateAdded = w.dateAdded
        m.favorite = w.favorite
        m.chapterFlags = w.chapterFlags
        m.viewerFlags = w.viewerFlags
        m.categories = w.categoryIds.compactMap { orderById[$0] }
        for (order, chapter) in work.chapters.enumerated() {
            let c = state.chapters[work.chapterKey(chapter)] ?? ChapterState()
            var record = BackupChapterRecord(url: chapter.url, name: chapter.name)
            record.scanlator = chapter.scanlator
            record.read = c.read
            record.bookmark = c.bookmark
            record.lastPageRead = c.lastPageRead
            record.pagesLeft = c.pagesLeft
            record.dateFetch = c.dateFetch
            record.dateUpload = chapter.dateUpload
            record.chapterNumber = Float(chapter.chapterNumber)
            record.sourceOrder = order
            m.chapters.append(record)
            if let lastRead = c.lastRead {
                m.history.append(BackupHistoryRecord(url: chapter.url, lastRead: lastRead, readDuration: c.readDuration))
            }
        }
        return m
    }

    // MARK: Restoring

    public struct RestoreResult: Equatable, Sendable {
        /// Works of the local source restored.
        public var works = 0
        /// Works of online sources restored (E-5).
        public var online = 0
        /// Works of online sources skipped (a restore without the online library).
        public var skipped = 0
        public var positions = 0
        public var preferences = 0

        public init(works: Int = 0, online: Int = 0, skipped: Int = 0, positions: Int = 0, preferences: Int = 0) {
            self.works = works
            self.online = online
            self.skipped = skipped
            self.positions = positions
            self.preferences = preferences
        }
    }

    /// Merges `backup` into `state` (and the preferences into `store`), as Android's restorers do:
    /// - categories missing by name are added;
    /// - a work takes the backup's library state, date added, categories (by order, then by name), chapter flags and
    ///   reading mode;
    /// - a chapter takes the backup's progress, except that a chapter read here stays read with its page, and a page
    ///   here is kept when the backup has none; bookmarks are kept from both;
    /// - the history takes the later read time and the longer duration;
    /// - a text position is taken unless the one here is newer.
    /// Works whose folder is not here yet keep their state for when it appears. Works of online sources go to
    /// `online` (what the backup says about them; their chapters too), and are skipped without it.
    public static func restore(_ backup: AndroidBackup, into state: inout LibraryState, preferences store: PreferenceStore?,
                               online: OnlineLibrary? = nil) -> RestoreResult {
        var result = RestoreResult()
        for c in backup.categories.sorted(by: { $0.order < $1.order }) where !state.categories.contains(where: { $0.name == c.name }) {
            let order = (state.categories.map(\.order).max() ?? -1) + 1
            state.categories.append(LibraryCategory(id: state.nextCategoryId, name: c.name, order: order, flags: c.flags))
            state.nextCategoryId += 1
        }
        for m in backup.mangas {
            // The keys of the work and its chapters in the state: the folder and "folder/file" for the local source.
            let workKey: String
            let chapterKey: (String) -> String
            if m.source == localSourceId {
                result.works += 1
                workKey = m.url
                chapterKey = { $0 }
            } else if let online {
                let work = onlineWork(m, backup: backup, kept: online.work(OnlineKeys.work(String(m.source), m.url)))
                online.put(work)
                result.online += 1
                workKey = work.id
                chapterKey = { OnlineKeys.chapter(work.sourceId, $0) }
            } else {
                result.skipped += 1
                continue
            }
            var w = state.works[workKey] ?? WorkState()
            w.favorite = m.favorite
            if m.dateAdded > 0 { w.dateAdded = m.dateAdded }
            let ids: [Int64] = m.categories.compactMap { order in
                guard let name = backup.categories.first(where: { $0.order == order })?.name else { return nil }
                return state.categories.first { $0.name == name }?.id
            }
            if !ids.isEmpty { w.categoryIds = ids }
            w.chapterFlags = m.chapterFlags
            if let v = m.viewerFlags { w.viewerFlags = v } else if m.viewer != 0 { w.viewerFlags = m.viewer }
            state.works[workKey] = w
            for chapter in m.chapters {
                var c = state.chapters[chapterKey(chapter.url)] ?? ChapterState()
                let here = c
                c.read = chapter.read
                c.lastPageRead = chapter.lastPageRead
                c.pagesLeft = chapter.pagesLeft
                if here.read && !chapter.read {
                    c.read = true
                    c.lastPageRead = here.lastPageRead
                    c.pagesLeft = here.pagesLeft
                } else if chapter.lastPageRead == 0 && here.lastPageRead != 0 {
                    c.lastPageRead = here.lastPageRead
                    c.pagesLeft = here.pagesLeft
                }
                c.bookmark = chapter.bookmark || here.bookmark
                if c.dateFetch == 0 { c.dateFetch = chapter.dateFetch }
                if let locator = EbookLocator.fromJSON(chapter.ebookPosition), (here.position?.updatedAt ?? Int64.min) < locator.updatedAt || here.position == nil {
                    c.position = locator
                    result.positions += 1
                }
                state.chapters[chapterKey(chapter.url)] = c
            }
            for h in m.history {
                var c = state.chapters[chapterKey(h.url)] ?? ChapterState()
                c.lastRead = max(h.lastRead, c.lastRead ?? 0)
                c.readDuration = max(h.readDuration, c.readDuration)
                state.chapters[chapterKey(h.url)] = c
            }
        }
        if let store {
            for p in backup.preferences where preferenceType(p.key) != nil {
                store.set(p.key, p.value.text)
                result.preferences += 1
            }
        }
        return result
    }

    /// An online work from its backup record: the source's name from the backup's sources, the chapters in the source's
    /// order. What is kept here already stays where the backup has nothing (a backup without chapters).
    static func onlineWork(_ m: BackupMangaRecord, backup: AndroidBackup, kept: OnlineWork?) -> OnlineWork {
        let sourceId = String(m.source)
        let name = backup.sources.first { $0.id == m.source }?.name ?? kept?.sourceName ?? sourceId
        let manga = SourceManga(url: m.url, title: m.title, artist: m.artist, author: m.author, description: m.description,
                                genre: m.genre.isEmpty ? nil : m.genre.joined(separator: ", "), status: m.status,
                                thumbnailUrl: m.thumbnailUrl, initialized: true, memo: kept?.manga.memo ?? [:])
        let chapters = m.chapters.sorted { $0.sourceOrder < $1.sourceOrder }.map { c in
            SourceChapter(url: c.url, name: c.name, dateUpload: c.dateUpload, chapterNumber: Double(c.chapterNumber),
                          scanlator: c.scanlator,
                          memo: kept?.chapters.first(where: { $0.url == c.url })?.memo ?? [:])
        }
        return OnlineWork(sourceId: sourceId, sourceName: name, manga: kept.map { $0.manga.updated(with: manga) } ?? manga,
                          chapters: chapters.isEmpty ? kept?.chapters ?? [] : chapters, lastUpdate: kept?.lastUpdate ?? 0)
    }

    /// The file name Android gives backups (Backup.getFilename), with Bookmania's package name.
    public static func fileName(date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd_HH-mm"
        return "io.github.n09527.bookmania_\(f.string(from: date)).tachibk"
    }
}

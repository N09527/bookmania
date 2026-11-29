import BookmaniaCore
import Foundation

/// The local source and the library state together, for the screens (Android's library, manga details, recents
/// presenters). Scans `local/` in the background; follows the library store.
@MainActor
final class LibraryModel: ObservableObject {
    /// Every work of the local source.
    @Published private(set) var works: [LocalWork] = []
    /// The online works kept (in the library, or read; E-5).
    @Published private(set) var online: [OnlineWork] = []
    @Published private(set) var state = LibraryState()
    /// Whether the chapter lists of the online works in the library are being fetched.
    @Published private(set) var isUpdatingOnline = false
    @Published private(set) var isScanning = false
    /// Changes when the library's sort, filters or display change, so the views read the preferences again.
    @Published var optionsVersion = 0

    let env = AppEnvironment.shared
    let preferences: LibraryPreferences
    private var observer: NSObjectProtocol?
    private var filesObserver: NSObjectProtocol?

    init() {
        preferences = LibraryPreferences(env.preferences)
        state = env.library.snapshot
        online = env.online.works
        observer = NotificationCenter.default.addObserver(forName: .libraryChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.state = AppEnvironment.shared.library.snapshot
                self?.online = AppEnvironment.shared.online.works
            }
        }
        // Book files the WebDAV sync downloaded.
        filesObserver = NotificationCenter.default.addObserver(forName: .syncDownloadedFiles, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func refresh() {
        guard !isScanning else { return }
        isScanning = true
        let store = env.library
        Task.detached(priority: .userInitiated) {
            AppPaths.prepare()
            let found = LocalLibrary.scan(root: AppPaths.local)
            // A chapter seen for the first time gets its fetch date (the updates list).
            let now = nowMillis()
            let known = store.snapshot.chapters
            let new = found.flatMap(\.chapters).filter { (known[$0.id]?.dateFetch ?? 0) == 0 }
            if !new.isEmpty {
                store.update { state in
                    for chapter in new {
                        var c = state.chapters[chapter.id] ?? ChapterState()
                        c.dateFetch = now
                        state.chapters[chapter.id] = c
                    }
                }
            }
            await MainActor.run {
                self.works = found
                self.isScanning = false
            }
        }
    }

    func work(_ id: String) -> LocalWork? { works.first { $0.id == id } }

    func item(_ work: LocalWork) -> LibraryEntry { LibraryQuery.item(work, state) }

    func onlineWork(_ key: String) -> OnlineWork? { online.first { $0.id == key } }

    func chapterState(_ id: String) -> ChapterState { state.chapters[id] ?? ChapterState() }

    func workState(_ id: String) -> WorkState { state.works[id] ?? WorkState() }

    var categories: [LibraryCategory] { state.categories.sorted { ($0.order, $0.id) < ($1.order, $1.id) } }

    func sections(search: String) -> [LibrarySection] {
        var options = preferences.options
        options.search = search
        return LibraryQuery.sections(works, state, options, online: online)
    }

    // MARK: Library

    func addToLibrary(_ work: LibraryWork, categories: [Int64]) {
        // An online work is kept with what its source said about it.
        if let online = work.online { env.online.put(online) }
        env.library.updateWork(work.id) { w in
            w.favorite = true
            if w.dateAdded == 0 { w.dateAdded = nowMillis() }
            w.categoryIds = categories
        }
    }

    func removeFromLibrary(_ work: LibraryWork) {
        env.library.updateWork(work.id) { $0.favorite = false }
    }

    func setCategories(_ work: LibraryWork, _ ids: [Int64]) {
        env.library.updateWork(work.id) { $0.categoryIds = ids }
    }

    // MARK: Online works

    /// Keeps what a source said about a work (its details, its chapters) when the work is kept: in the library, or
    /// read before. New chapters get their fetch date (the updates list), except the first time.
    func sourceUpdated(_ work: OnlineWork) {
        let old = env.online.work(work.id)
        guard old != nil || workState(work.id).favorite else { return }
        var updated = work
        updated.lastUpdate = nowMillis()
        if let old {
            let known = Set(old.chapters.map(\.url))
            let new = work.chapters.filter { !known.contains($0.url) }
            if !new.isEmpty {
                let now = nowMillis()
                env.library.update { state in
                    for chapter in new {
                        var c = state.chapters[work.chapterKey(chapter)] ?? ChapterState()
                        if c.dateFetch == 0 { c.dateFetch = now }
                        state.chapters[work.chapterKey(chapter)] = c
                    }
                }
            }
        }
        env.online.put(updated)
    }

    /// Fetches the chapter lists of the online works in the library from their sources (the library update).
    func updateOnlineWorks() async {
        let favorites = online.filter { workState($0.id).favorite }
        guard !favorites.isEmpty, !isUpdatingOnline, ExtensionRuntime.shared.isIncluded else { return }
        isUpdatingOnline = true
        defer { isUpdatingOnline = false }
        do {
            try await ExtensionRuntime.shared.start()
        } catch {
            return
        }
        let client = ExtensionRuntime.shared.client
        for work in favorites {
            guard let update = try? await client.mangaUpdate(work.sourceId, manga: work.manga, chapters: work.chapters) else { continue }
            var changed = work
            changed.manga = work.manga.updated(with: update.manga)
            changed.chapters = update.chapters
            sourceUpdated(changed)
        }
    }

    func setChapterFlags(_ work: LocalWork, _ flags: Int) {
        env.library.updateWork(work.id) { $0.chapterFlags = flags | ChapterFlags.sortLocal | ChapterFlags.filterLocal }
    }

    // MARK: Chapters

    func setRead(_ chapters: [LocalChapter], _ read: Bool) {
        env.library.update { state in
            for chapter in chapters {
                var c = state.chapters[chapter.id] ?? ChapterState()
                c.read = read
                // As on Android, "mark as unread" clears the progress too.
                if !read {
                    c.lastPageRead = 0
                    c.pagesLeft = 0
                }
                state.chapters[chapter.id] = c
            }
        }
    }

    func setBookmark(_ chapters: [LocalChapter], _ bookmark: Bool) {
        env.library.update { state in
            for chapter in chapters {
                var c = state.chapters[chapter.id] ?? ChapterState()
                c.bookmark = bookmark
                state.chapters[chapter.id] = c
            }
        }
    }

    /// Marks the chapters before `chapter` (reading order) read.
    func markPreviousRead(_ chapter: LocalChapter, in work: LocalWork) {
        guard let index = work.chapters.firstIndex(where: { $0.id == chapter.id }) else { return }
        setRead(Array(work.chapters[..<index]), true)
    }

    // MARK: History and updates

    /// A chapter in Recents: of a local work, or of an online one.
    struct HistoryEntry: Identifiable {
        let work: LibraryWork
        /// Its key in LibraryState.chapters.
        let chapterId: String
        let title: String
        let local: LocalChapter?
        let online: SourceChapter?
        let state: ChapterState
        var id: String { chapterId }
    }

    private func entries(_ include: (LibraryWork, ChapterState) -> Bool) -> [HistoryEntry] {
        let local = works.flatMap { work in
            work.chapters.compactMap { chapter -> HistoryEntry? in
                let c = state.chapters[chapter.id] ?? ChapterState()
                guard include(.local(work), c) else { return nil }
                return HistoryEntry(work: .local(work), chapterId: chapter.id, title: chapter.fileTitle, local: chapter,
                                    online: nil, state: c)
            }
        }
        let remote = online.flatMap { work in
            work.chapters.compactMap { chapter -> HistoryEntry? in
                let key = work.chapterKey(chapter)
                let c = state.chapters[key] ?? ChapterState()
                guard include(.online(work), c) else { return nil }
                return HistoryEntry(work: .online(work), chapterId: key, title: chapter.name, local: nil, online: chapter,
                                    state: c)
            }
        }
        return local + remote
    }

    /// Chapters read, the most recent first.
    var history: [HistoryEntry] {
        entries { _, c in c.lastRead != nil }.sorted { ($0.state.lastRead ?? 0) > ($1.state.lastRead ?? 0) }
    }

    /// New chapters of the works in the library, the newest first.
    var updates: [HistoryEntry] {
        entries { work, _ in state.works[work.id]?.favorite == true }
            .sorted { a, b in
                a.state.dateFetch != b.state.dateFetch ? a.state.dateFetch > b.state.dateFetch
                    : LocalLibrary.naturalCompare(a.title, b.title) == .orderedDescending
            }
    }

    func removeFromHistory(_ chapterId: String) {
        env.library.updateChapter(chapterId) { c in
            c.lastRead = nil
            c.readDuration = 0
        }
    }

    func clearHistory() {
        env.library.update { state in
            for (id, var c) in state.chapters where c.lastRead != nil {
                c.lastRead = nil
                c.readDuration = 0
                state.chapters[id] = c
            }
        }
    }
}

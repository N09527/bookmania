import Foundation
import Testing
@testable import BookmaniaCore

/// Online works in the library (E-5): their keys, the file they are kept in, and their reading progress.
@Suite struct OnlineLibraryTests {
    static let work = OnlineWork(
        sourceId: "-5523806433613667820", sourceName: "Test",
        manga: SourceManga(url: "/manga/1", title: "One", memo: ["k": .string("v")]),
        chapters: [SourceChapter(url: "/c/3", name: "3"), SourceChapter(url: "/c/2", name: "2"), SourceChapter(url: "/c/1", name: "1")]
    )

    @Test func keys() throws {
        let key = OnlineKeys.work("-5523806433613667820", "/manga/1:a")
        #expect(key == "/online/-5523806433613667820:/manga/1:a")
        let parsed = try #require(OnlineKeys.parseWork(key))
        #expect(parsed.sourceId == "-5523806433613667820")
        #expect(parsed.url == "/manga/1:a")
        #expect(OnlineKeys.parseWork("Some folder") == nil)
        #expect(OnlineKeys.parseWork("/online/notanumber:/x") == nil)

        // A chapter whose url is its work's (a one-shot) has its own key.
        let chapter = OnlineKeys.chapter("7", "/manga/1")
        #expect(chapter != OnlineKeys.work("7", "/manga/1"))
        #expect(OnlineKeys.parseChapter(chapter)?.url == "/manga/1")
        #expect(OnlineKeys.parseChapter(OnlineKeys.work("7", "/manga/1")) == nil)

        // The sync format's keys: the local source (0) is not an online one.
        #expect(OnlineKeys.syncKey("7", "/m") == "7:/m")
        #expect(OnlineKeys.parseSyncKey("7:/m")?.url == "/m")
        #expect(OnlineKeys.parseSyncKey("-7:/m")?.sourceId == "-7")
        #expect(OnlineKeys.parseSyncKey("0:Folder") == nil)
        #expect(OnlineKeys.parseSyncKey("Folder") == nil)
    }

    @Test func keptInAFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("online-\(UUID().uuidString)/online.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let library = OnlineLibrary(file: file)
        library.put(Self.work)
        #expect(library.work(Self.work.id) == Self.work)
        #expect(library.chapter(Self.work.chapterKey(Self.work.chapters[1]))?.chapter.name == "2")

        let again = OnlineLibrary(file: file)
        #expect(again.works == [Self.work])
        #expect(again.work(Self.work.id)?.manga.memo == ["k": .string("v")])
        again.remove(Self.work.id)
        #expect(OnlineLibrary(file: file).works.isEmpty)
    }

    @Test func progress() {
        let store = LibraryStore(file: nil)
        let work = Self.work
        let first = work.chapterKey(work.chapters[2])
        #expect(OnlineProgress.next(work, in: store.snapshot)?.url == "/c/1")
        OnlineProgress.save(store, chapterKey: first, page: 1, pageCount: 4, now: 1000, incognito: false)
        #expect(store.chapter(first).lastPageRead == 1)
        #expect(store.chapter(first).pagesLeft == 2)
        #expect(!store.chapter(first).read)
        #expect(store.chapter(first).lastRead == 1000)
        OnlineProgress.save(store, chapterKey: first, page: 3, pageCount: 4, now: 2000, incognito: true)
        #expect(store.chapter(first).read)
        #expect(store.chapter(first).pagesLeft == 0)
        #expect(store.chapter(first).lastRead == 1000) // not while incognito
        #expect(OnlineProgress.unread(work, in: store.snapshot) == 2)
        #expect(OnlineProgress.next(work, in: store.snapshot)?.url == "/c/2")
    }
}

/// Online works in the library's sections, with local ones (E-5).
@Suite struct OnlineLibraryQueryTests {
    @Test func onlineWorksAreInTheLibrary() {
        var state = LibraryState()
        let online = OnlineWork(sourceId: "7", sourceName: "Test",
                                manga: SourceManga(url: "/m", title: "Online one", author: "Writer", genre: "Action, Drama", status: 2),
                                chapters: [SourceChapter(url: "/c/2", name: "2", dateUpload: 2000), SourceChapter(url: "/c/1", name: "1", dateUpload: 1000)],
                                lastUpdate: 500)
        let other = OnlineWork(sourceId: "7", sourceName: "Test", manga: SourceManga(url: "/n", title: "Not kept"))
        var kept = WorkState()
        kept.favorite = true
        state.works[online.id] = kept
        var read = ChapterState()
        read.read = true
        read.lastRead = 3000
        state.chapters[online.chapterKey(online.chapters[1])] = read

        let sections = LibraryQuery.sections([], state, LibraryOptions(), online: [online, other])
        let items = sections.flatMap(\.items)
        #expect(items.map(\.work.title) == ["Online one"])
        let item = items[0]
        #expect(item.unread == 1 && item.readCount == 1)
        #expect(item.lastRead == 3000)
        #expect(item.latestChapter == 2000)
        #expect(item.dateFetched == 500)
        #expect(item.total == 2)
        #expect(item.work.online == online)
        #expect(LibraryQuery.matches(item, LibraryOptions(search: "drama")))
        #expect(LibraryQuery.matches(item, LibraryOptions(filterCompleted: 1)))
        #expect(!LibraryQuery.matches(item, LibraryOptions(filterUnread: 2)))
    }
}

/// Online works in Android's backup (E-5): written as Android writes them, and restored into the online library.
@Suite struct OnlineBackupTests {
    static func folder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("online-backup-\(UUID().uuidString)")
    }

    @Test func roundTrip() throws {
        let work = OnlineWork(
            sourceId: "-5523806433613667820", sourceName: "Bookmania Test",
            manga: SourceManga(url: "/manga/1", title: "One", author: "A", genre: "Action, Drama", status: 2, thumbnailUrl: "https://t/1.png"),
            chapters: [SourceChapter(url: "/c/2", name: "Chapter 2", dateUpload: 2000, chapterNumber: 2, scanlator: "S"),
                       SourceChapter(url: "/c/1", name: "Chapter 1", dateUpload: 1000, chapterNumber: 1)]
        )
        var state = LibraryState()
        var w = WorkState()
        w.favorite = true
        w.dateAdded = 123
        state.works[work.id] = w
        var c = ChapterState()
        c.read = true
        c.lastRead = 5000
        c.readDuration = 60
        state.chapters[work.chapterKey(work.chapters[1])] = c
        let notKept = OnlineWork(sourceId: "9", sourceName: "Other", manga: SourceManga(url: "/x", title: "Nothing read"))

        let backup = BackupMapper.backup(works: [], state: state, preferences: [:], online: [work, notKept])
        #expect(backup.mangas.count == 1)
        let m = try #require(backup.mangas.first)
        #expect(m.source == -5523806433613667820)
        #expect(m.url == "/manga/1")
        #expect(m.genre == ["Action", "Drama"])
        #expect(m.chapters.map(\.sourceOrder) == [0, 1])
        #expect(m.chapters.map(\.url) == ["/c/2", "/c/1"])
        #expect(m.history.map(\.url) == ["/c/1"])
        #expect(backup.sources.map(\.name) == ["Bookmania Test"])

        // Through the file format, then into an empty library.
        let read = try AndroidBackup.read(backup.write())
        let file = Self.folder().appendingPathComponent("online.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let online = OnlineLibrary(file: file)
        var restored = LibraryState()
        let result = BackupMapper.restore(read, into: &restored, preferences: nil, online: online)
        #expect(result.online == 1 && result.skipped == 0 && result.works == 0)
        let back = try #require(online.work(work.id))
        #expect(back.sourceName == "Bookmania Test")
        #expect(back.manga.title == "One" && back.manga.thumbnailUrl == "https://t/1.png" && back.manga.status == 2)
        #expect(back.chapters.map(\.url) == ["/c/2", "/c/1"])
        #expect(back.chapters.first?.scanlator == "S")
        #expect(restored.works[work.id]?.favorite == true)
        #expect(restored.works[work.id]?.dateAdded == 123)
        let chapter = try #require(restored.chapters[work.chapterKey(work.chapters[1])])
        #expect(chapter.read && chapter.lastRead == 5000 && chapter.readDuration == 60)

        // Without the online library, online works are skipped (as before).
        var plain = LibraryState()
        #expect(BackupMapper.restore(read, into: &plain, preferences: nil).skipped == 1)
        #expect(plain.works.isEmpty)
    }
}

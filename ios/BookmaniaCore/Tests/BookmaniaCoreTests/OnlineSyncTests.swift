import Foundation
import Testing
@testable import BookmaniaCore

/// Online works in the WebDAV sync (E-5): under the sync format's keys ("<source id>:<url>", chapters by url), with
/// another device (Android) that has them.
@Suite struct OnlineSyncTests {
    final class Clock: @unchecked Sendable { var now: Int64 = 2_000_000 }

    let server = InMemoryWebDAV()
    let clock = Clock()
    let store = LibraryStore(file: nil)
    let online: OnlineLibrary
    let ios: SyncEngine
    let other = FakeDevice("a0000000-0000-4000-8000-00000000000a")
    let otherSync: SyncEngine

    init() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("online-sync-\(UUID().uuidString)")
        let root = tmp.appendingPathComponent("local")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        online = OnlineLibrary(file: tmp.appendingPathComponent("online.json"))
        let prefs = MemoryPreferenceStore()
        let adapter = LibrarySyncAdapter(store: store, preferences: prefs, allPreferences: { prefs.values }, localRoot: root,
                                         directory: tmp.appendingPathComponent("sync"), online: online)
        let dav = try WebDAVClient(baseURL: server.base, user: "reader", password: "secret", transport: server)
        let clock = clock
        ios = SyncEngine(dav: dav, device: Sync.DeviceInfo(id: "b0000000-0000-4000-8000-00000000000b", name: "iPad", platform: "ios", app: "t"), adapter: adapter) { clock.now }
        otherSync = SyncEngine(dav: dav, device: Sync.DeviceInfo(id: other.id, name: "phone", platform: "android", app: "t"), adapter: other) { clock.now }
        other.canCreate = { _ in true }
    }

    @Test func anAndroidOnlineWorkComesWithItsProgress() async throws {
        let key = "-5523806433613667820:/manga/1"
        other.works[key] = Sync.WorkValue(favorite: true, added: 1000)
        other.setChapter(key, "/c/1", Sync.ChapterValue(read: true, page: 7, lastRead: 5000, duration: 600))
        _ = try await otherSync.syncLibrary()
        _ = try await otherSync.syncWork(key, push: true)

        clock.now += 1000
        _ = try await ios.syncLibrary()
        let workKey = OnlineKeys.work("-5523806433613667820", "/manga/1")
        #expect(store.snapshot.works[workKey]?.favorite == true)
        #expect(store.snapshot.works[workKey]?.dateAdded == 1000)
        // Not known here yet: a placeholder until the source is asked, with the chapter by its url.
        let placeholder = try #require(online.work(workKey))
        #expect(placeholder.manga.title == "/manga/1")
        #expect(placeholder.chapters.map(\.url) == ["/c/1"])
        let chapter = store.chapter(OnlineKeys.chapter("-5523806433613667820", "/c/1"))
        #expect(chapter.read && chapter.lastPageRead == 7 && chapter.lastRead == 5000 && chapter.readDuration == 600)
        // Local keys are untouched: no "0:/online/..." work.
        #expect(store.snapshot.works.keys.allSatisfy { OnlineKeys.isOnline($0) })
    }

    @Test func readingOnTheIPadGoesBack() async throws {
        let work = OnlineWork(sourceId: "7", sourceName: "Test", manga: SourceManga(url: "/m", title: "M"),
                              chapters: [SourceChapter(url: "/c/2", name: "2"), SourceChapter(url: "/c/1", name: "1")])
        online.put(work)
        store.updateWork(work.id) { w in
            w.favorite = true
            w.dateAdded = 100
        }
        OnlineProgress.save(store, chapterKey: work.chapterKey(work.chapters[1]), page: 3, pageCount: 10, now: clock.now, incognito: false)
        _ = try await ios.syncLibrary(libraryWorks: [SyncIds.syncKey(libraryKey: work.id)])
        _ = try await ios.syncWork("7:/m", push: true)

        clock.now += 1000
        // The other device has the work's chapters (Android updates the chapters it has).
        other.setChapter("7:/m", "/c/1", Sync.ChapterValue())
        other.setChapter("7:/m", "/c/2", Sync.ChapterValue())
        _ = try await otherSync.syncLibrary()
        _ = try await otherSync.syncWork("7:/m", push: false)
        #expect(other.works["7:/m"]?.favorite == true)
        #expect(other.works.keys.contains { $0.hasPrefix("0:") } == false)
        #expect(other.chapter("7:/m", "/c/1")?.page == 3)
        #expect(other.chapter("7:/m", "/c/1")?.left == 6)
    }

    @Test func keysOfTheLibraryAndOfTheSync() {
        #expect(SyncIds.syncKey(libraryKey: "作品") == "0:作品")
        #expect(SyncIds.syncKey(libraryKey: OnlineKeys.work("7", "/m")) == "7:/m")
        #expect(SyncIds.libraryKey(syncKey: "0:作品") == "作品")
        #expect(SyncIds.libraryKey(syncKey: "7:/m") == OnlineKeys.work("7", "/m"))
        #expect(SyncIds.libraryKey(syncKey: "nonsense") == nil)
    }
}

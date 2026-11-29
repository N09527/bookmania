import Foundation
import Testing
@testable import BookmaniaCore

/// Readify's progress exchange, as Android's ReadifyBridgeTest, on the same files.
@Suite struct ReadifyTests {
    static let fixtures = Fixtures.sync.deletingLastPathComponent().appendingPathComponent("readify")

    static func fixture(_ name: String) throws -> Data { try Data(contentsOf: fixtures.appendingPathComponent(name)) }

    /// Byte i is (i * 31 + 7) % 256, as in fingerprints.json.
    static func pattern(_ n: Int) -> Data { Data((0 ..< n).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) }) }

    static func json(_ data: Data) throws -> ReadifyJSON { try JSONDecoder().decode(ReadifyJSON.self, from: data) }

    static func object(_ value: ReadifyJSON?) -> [String: ReadifyJSON] { value?.object ?? [:] }

    // MARK: Readify's file

    @Test func theFingerprintIsReadifys() throws {
        guard case let .array(cases)? = Self.object(try Self.json(try Self.fixture("fingerprints.json")))["cases"] else {
            Issue.record("no cases")
            return
        }
        #expect(cases.count == 7)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("readify-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for c in cases {
            let o = Self.object(c)
            let length = Int(o["length"]?.long ?? -1)
            let url = folder.appendingPathComponent("\(length)")
            try Self.pattern(length).write(to: url)
            #expect(try Readify.fingerprint(of: url, length: Int64(length)) == o["hash"]?.text, "length \(length)")
        }
    }

    @Test func theSHA256IsTheStandardOne() {
        let hex = { (bytes: [UInt8]) in bytes.map { String(format: "%02x", $0) }.joined() }
        #expect(hex(SHA256.hash([])) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(hex(SHA256.hash(Array("abc".utf8))) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        #expect(hex(SHA256.hash(Array("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq".utf8)))
            == "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1")
    }

    @Test func theRecordsAreReadWithReadifysNamesAndDefaults() throws {
        let state = try ReadifyState(try Self.fixture("sync_state.json"))
        #expect(state.records.count == 5)
        let a = state.records[0]
        #expect(a.id == "1f0e6a3c-58a4-4e0e-9a51-1b7d1a8f0a01")
        #expect(a.format == "EPUB")
        #expect(a.contentType == "TEXT")
        #expect(a.fileSizeBytes == 70000)
        #expect(a.contentHash == "52cb6e33e3bb6b62ff5b4b6f")
        #expect(a.lastChapterIndex == 1)
        #expect(a.lastCharOffset == 500)
        #expect(a.lastReadTime == 1_764_300_000_000)
        #expect(abs(a.readingProgress - 0.4) < 1e-9)
        #expect(a.hasStartedReading && !a.isRead)
        let comic = state.records[1]
        #expect(comic.contentType == "COMIC")
        #expect(comic.lastPageIndex == 3)
        #expect(comic.contentHash == "")
    }

    @Test func aFileReadifyWouldNotWriteIsRefused() {
        #expect(throws: SyncError.self) { try ReadifyState(Data("[1, 2]".utf8)) }
        #expect(throws: SyncError.self) { try ReadifyState(Data("not json".utf8)) }
        do {
            _ = try ReadifyState(Data(#"{"schemaVersion": 2, "books": []}"#.utf8))
            Issue.record("accepted schema 2")
        } catch let e as SyncError {
            #expect(e.kind == .format)
        } catch {
            Issue.record("\(error)")
        }
    }

    @Test func writingChangesOnlyTheFieldsGivenAndKeepsEverythingElse() throws {
        let original = Self.object(try Self.json(try Self.fixture("sync_state.json")))
        let state = try ReadifyState(try Self.fixture("sync_state.json"))
        let written = Self.object(try Self.json(try state.write([1: ["lastPageIndex": .int(7), "newField": .string("x")]], now: 1_764_500_000_000)))
        #expect(written["updatedAtMs"] == .int(1_764_500_000_000))
        for key in Set(original.keys).subtracting(["updatedAtMs", "books"]) { #expect(original[key] == written[key], "\(key)") }
        guard case let .array(before)? = original["books"], case let .array(after)? = written["books"] else {
            Issue.record("no books")
            return
        }
        #expect(before.count == after.count)
        for i in before.indices where i != 1 { #expect(before[i] == after[i], "book \(i)") }
        let comic = Self.object(after[1])
        #expect(comic["lastPageIndex"] == .int(7))
        #expect(comic["newField"] == .string("x"))
        for (key, value) in Self.object(before[1]) where key != "lastPageIndex" { #expect(comic[key] == value, "\(key)") }
        #expect(Self.object(after[0])["laterField"] == .object(["kept": .bool(true)]))
        #expect(written["laterTopLevel"] == .array([.int(1), .int(2), .int(3)]))
        // Readify reads the booleans and numbers it wrote as such.
        #expect(Self.object(after[0])["isRead"] == .bool(false))
        #expect(Self.object(after[0])["readingProgress"] == .double(0.4))
    }

    // MARK: Positions

    /// A cover without text, three chapters, a picture page: Readify's chapters are spines 1, 2 and 4.
    static let text = ReadifyText(hrefs: ["cover.xhtml", "c1.xhtml", "c2.xhtml", "pic.xhtml", "c3.xhtml"], counts: [0, 1000, 2000, 0, 1000])

    static func locator(_ json: String?) throws -> [String: ReadifyJSON] { object(try Self.json(Data((json ?? "{}").utf8))) }

    static func number(_ value: ReadifyJSON?) -> Double { value?.number ?? .nan }

    @Test func readifysChapterIsKeptAndThePlaceInItIsTheNearerEstimate() throws {
        let l = try Self.locator(ReadifyPositions.locator(Self.text, chapterIndex: 1, charOffset: 500, progress: 0.4, chapterPage: 12, updatedAt: 5))
        #expect(l["spine"] == .int(2))
        #expect(l["href"] == .string("c2.xhtml"))
        #expect(abs(Self.number(l["progression"]) - 0.25) < 1e-9)
        #expect(abs(Self.number(l["total"]) - 0.375) < 1e-9)
        #expect(l["chapterPage"] == .int(12))
        #expect(l["updatedAt"] == .int(5))
        #expect(abs(Self.number(try Self.locator(ReadifyPositions.locator(Self.text, chapterIndex: 2, charOffset: 900, progress: 0.1, chapterPage: nil, updatedAt: 0))["progression"])) < 1e-9)
        let later = try Self.locator(ReadifyPositions.locator(Self.text, chapterIndex: 0, charOffset: 900, progress: 0.9, chapterPage: nil, updatedAt: 0))
        #expect(later["spine"] == .int(1))
        #expect(abs(Self.number(later["progression"]) - 0.9) < 1e-9)
        #expect(later["chapterPage"] == nil)
        #expect(abs(Self.number(try Self.locator(ReadifyPositions.locator(Self.text, chapterIndex: 1, charOffset: 0, progress: 0.3, chapterPage: nil, updatedAt: 0))["progression"])) < 1e-9)
    }

    @Test func withoutAChapterOnlyTheFractionCounts() throws {
        let l = try Self.locator(ReadifyPositions.locator(Self.text, chapterIndex: nil, charOffset: 0, progress: 0.9, chapterPage: nil, updatedAt: 0))
        #expect(l["spine"] == .int(4))
        #expect(abs(Self.number(l["progression"]) - 0.6) < 1e-9)
        let end = try Self.locator(ReadifyPositions.locator(Self.text, chapterIndex: nil, charOffset: 0, progress: 1, chapterPage: nil, updatedAt: 0))
        #expect(end["spine"] == .int(4))
        #expect(abs(Self.number(end["progression"]) - 1) < 1e-9)
        #expect(try Self.locator(ReadifyPositions.locator(Self.text, chapterIndex: 9, charOffset: 10, progress: 0.9, chapterPage: nil, updatedAt: 0))["spine"] == .int(4))
        #expect(ReadifyPositions.locator(ReadifyText(hrefs: ["a"], counts: [0]), chapterIndex: 0, charOffset: 0, progress: 0.5, chapterPage: nil, updatedAt: 0) == nil)
    }

    @Test func bookmaniasPositionBecomesReadifysChapterCharacterAndFraction() {
        #expect(ReadifyPositions.readify(Self.text, locator: #"{"spine":2,"href":"c2.xhtml","progression":0.25,"total":0.375}"#)
            == ReadifyPosition(chapterIndex: 1, charOffset: 500, progress: 0.375))
        #expect(abs((ReadifyPositions.readify(Self.text, locator: #"{"spine":2,"href":"c2.xhtml","progression":0.25}"#)?.progress ?? 0) - 0.375) < 1e-9)
        #expect(ReadifyPositions.readify(Self.text, locator: #"{"spine":3,"href":"pic.xhtml","pageProgression":0.5}"#)
            == ReadifyPosition(chapterIndex: 2, charOffset: 0, progress: 0.75))
        #expect(ReadifyPositions.readify(Self.text, locator: #"{"spine":2,"href":"c1.xhtml","progression":0.5}"#)?.chapterIndex == 0)
        #expect(ReadifyPositions.readify(Self.text, locator: "{") == nil)
        #expect(ReadifyPositions.readify(Self.text, locator: #"{"href":"c1.xhtml"}"#) == nil)
    }

    // MARK: The exchange

    final class Store: ReadifyBaselineStore {
        var baseline = ReadifyBaseline()
        func load() -> ReadifyBaseline { baseline }
        func save(_ baseline: ReadifyBaseline) { self.baseline = baseline }
    }

    final class Books: ReadifyBooks {
        let text: ReadifyText?
        init(_ text: ReadifyText?) { self.text = text }
        func text(work: String, path: String) -> ReadifyText? { path.hasSuffix(".epub") ? text : nil }
    }

    static let epub = "Work A/Book A.epub"
    static let comic = "Comics/Vol 1.cbz"
    static let workA = "0:Work A"
    static let comics = "0:Comics"
    static let statePath = "Readify/sync_state.json"

    final class Setup {
        let server = InMemoryWebDAV()
        let device = FakeDevice("bookmania")
        let store = Store()
        var now: Int64 = 1_764_600_000_000
        var bridge: ReadifyBridge!

        init(epub: Sync.ChapterValue = Sync.ChapterValue(), comic: Sync.ChapterValue = Sync.ChapterValue(), state: Data? = try? ReadifyTests.fixture("sync_state.json")) throws {
            server.collections.insert("Readify")
            if let state { server.files[ReadifyTests.statePath] = state }
            device.files[ReadifyTests.epub] = ReadifyTests.pattern(70000)
            device.files[ReadifyTests.comic] = ReadifyTests.pattern(5000)
            device.files["Work A/cover.jpg"] = ReadifyTests.pattern(10)
            device.setChapter(ReadifyTests.workA, ReadifyTests.epub, epub)
            device.setChapter(ReadifyTests.comics, ReadifyTests.comic, comic)
            let dav = try WebDAVClient(baseURL: server.base, user: "reader", password: "secret", transport: server)
            bridge = ReadifyBridge(dav: dav, folder: ["Readify"], adapter: device, files: device, books: Books(ReadifyTests.text), store: store) { [unowned self] in self.now }
        }

        func sync() async throws -> ReadifyResult { try await bridge.sync(works: [ReadifyTests.workA, ReadifyTests.comics]) }

        func book(_ i: Int) throws -> [String: ReadifyJSON] {
            guard case let .array(books)? = ReadifyTests.object(try ReadifyTests.json(server.files[ReadifyTests.statePath] ?? Data()))["books"] else { return [:] }
            return ReadifyTests.object(books[i])
        }

        /// Readify's own sync: sets fields of a book in the file on the server.
        func readifyWrites(_ i: Int, _ fields: [String: ReadifyJSON]) throws {
            var root = ReadifyTests.object(try ReadifyTests.json(server.files[ReadifyTests.statePath] ?? Data()))
            guard case var .array(books)? = root["books"] else { return }
            var b = ReadifyTests.object(books[i])
            for (k, v) in fields { b[k] = v }
            books[i] = .object(b)
            root["books"] = .array(books)
            server.files[ReadifyTests.statePath] = try JSONEncoder().encode(ReadifyJSON.object(root))
        }
    }

    @Test func nothingHappensWithoutReadifysFile() async throws {
        let s = try Setup(state: nil)
        #expect(try await s.sync() == ReadifyResult(found: false))
        #expect(!s.server.requests.contains { $0.hasPrefix("PUT") })
        #expect(s.store.baseline == ReadifyBaseline())
    }

    @Test func firstPairingTakesTheNewerProgressEachWay() async throws {
        let s = try Setup(epub: Sync.ChapterValue(page: 3, left: 40, lastRead: 1_764_000_000_000, duration: 77),
                          comic: Sync.ChapterValue(page: 6, left: 4, lastRead: 1_764_500_000_000))
        let result = try await s.sync()
        #expect(result.found)
        #expect(result.matched == 2)
        #expect(result.toBookmania == [Self.epub])
        #expect(result.toReadify == [Self.comic])

        let e = try #require(s.device.chapter(Self.workA, Self.epub))
        #expect(!e.read)
        #expect(e.page == 3)
        #expect(e.lastRead == 1_764_300_000_000)
        #expect(e.duration == 77)
        let l = try Self.locator(e.locator)
        #expect(l["spine"] == .int(2))
        #expect(abs(Self.number(l["progression"]) - 0.25) < 1e-9)
        #expect(l["chapterPage"] == .int(3))

        let c = try s.book(1)
        #expect(c["lastPageIndex"] == .int(6))
        #expect(abs(Self.number(c["readingProgress"]) - 0.7) < 1e-9)
        #expect(c["lastReadTime"] == .int(1_764_500_000_000))
        #expect(c["hasStartedReading"] == .bool(true))
        #expect(c["isRead"] == .bool(false))
        guard case let .array(original)? = Self.object(try Self.json(try Self.fixture("sync_state.json")))["books"] else { return }
        for i in [0, 2, 3, 4] { #expect(.object(try s.book(i)) == original[i], "book \(i)") }
        #expect(s.server.ifMatches.count == 1 && s.server.ifMatches[0] != nil)

        let again = try await s.sync()
        #expect(again.matched == 2)
        #expect(again.toBookmania.isEmpty && again.toReadify.isEmpty)
        #expect(s.server.requests.filter { $0.hasPrefix("PUT") }.count == 1)
    }

    @Test func aBookReadifyNeverOpenedDoesNotClearTheProgressHere() async throws {
        let s = try Setup(comic: Sync.ChapterValue(page: 2, left: 7, lastRead: 1_700_000_000_000))
        try s.readifyWrites(1, ["readingProgress": .double(0), "hasStartedReading": .bool(false)])
        let result = try await s.sync()
        #expect(result.toReadify == [Self.comic])
        #expect(s.device.chapter(Self.comics, Self.comic)?.page == 2)
        #expect(try s.book(1)["lastPageIndex"] == .int(2))
        #expect(try s.book(1)["lastReadTime"] == .int(1_764_100_000_001))
    }

    @Test func laterChangesGoTheWayTheyWereMade() async throws {
        let s = try Setup(epub: Sync.ChapterValue(lastRead: 1_764_000_000_000), comic: Sync.ChapterValue(page: 6, left: 3, lastRead: 1_764_500_000_000))
        _ = try await s.sync()

        // Marked as read here: goes to Readify.
        var e0 = try #require(s.device.chapter(Self.workA, Self.epub))
        e0.read = true
        s.device.setChapter(Self.workA, Self.epub, e0)
        s.now = 1_764_700_000_000
        #expect(try await s.sync().toReadify == [Self.epub])
        #expect(try s.book(0)["isRead"] == .bool(true))
        #expect(abs(Self.number(try s.book(0)["readingProgress"]) - 1) < 1e-9)
        #expect(try s.book(0)["lastReadTime"] == .int(1_764_300_000_001))

        // Marked as unread in Readify: comes here, the position cleared.
        try s.readifyWrites(0, ["isRead": .bool(false), "hasStartedReading": .bool(false), "readingProgress": .double(0),
                                "lastChapterIndex": .int(0), "lastCharOffset": .int(0), "lastReadTime": .int(1_764_800_000_000)])
        #expect(try await s.sync().toBookmania == [Self.epub])
        let e = try #require(s.device.chapter(Self.workA, Self.epub))
        #expect(!e.read && e.page == 0 && e.locator == nil)

        // Both changed: the newer wins.
        var c0 = try #require(s.device.chapter(Self.comics, Self.comic))
        c0.page = 8
        c0.left = 1
        c0.lastRead = 1_764_900_000_000
        s.device.setChapter(Self.comics, Self.comic, c0)
        try s.readifyWrites(1, ["lastPageIndex": .int(4), "lastReadTime": .int(1_764_850_000_000)])
        #expect(try await s.sync().toReadify == [Self.comic])
        #expect(try s.book(1)["lastPageIndex"] == .int(8))
        #expect(try s.book(1)["lastReadTime"] == .int(1_764_900_000_000))
    }

    @Test func whenReadifyWritesInBetweenTheRunStartsAgain() async throws {
        let s = try Setup(comic: Sync.ChapterValue(page: 6, left: 3, lastRead: 1_764_500_000_000))
        var once = true
        s.server.beforePut = { [unowned s] path in
            guard once, path == Self.statePath else { return }
            once = false
            try? s.readifyWrites(1, ["lastPageIndex": .int(8), "lastReadTime": .int(1_764_550_000_000)])
        }
        let result = try await s.sync()
        #expect(Set(result.toBookmania) == [Self.comic, Self.epub])
        #expect(result.toReadify.isEmpty)
        #expect(s.device.chapter(Self.comics, Self.comic)?.page == 8)
        #expect(s.device.chapter(Self.comics, Self.comic)?.left == 1) // the last of 9 pages: 1 left, as the readers keep it
        #expect(s.device.chapter(Self.comics, Self.comic)?.lastRead == 1_764_550_000_000)
        #expect(try s.book(1)["lastPageIndex"] == .int(8))
        #expect(s.server.ifMatches.count == 1)
        #expect(s.server.requests.filter { $0 == "GET \(Self.statePath)" }.count == 2)
    }

    @Test func aServerWithoutETagsIsWrittenAsReadifyWritesIt() async throws {
        let s = try Setup(comic: Sync.ChapterValue(page: 6, left: 3, lastRead: 1_764_500_000_000))
        s.server.sendsETags = false
        #expect(try await s.sync().toReadify == [Self.comic])
        #expect(s.server.ifMatches == [nil])
    }

    @Test func aPDFOrAWorkLeftOutIsNotPaired() async throws {
        let s = try Setup(comic: Sync.ChapterValue(page: 6, left: 3, lastRead: 1_764_500_000_000))
        let result = try await s.bridge.sync(works: [Self.workA])
        #expect(result.matched == 1)
        #expect(Set(s.store.baseline.pairs.keys) == ["1f0e6a3c-58a4-4e0e-9a51-1b7d1a8f0a01"])
        #expect(s.store.baseline.fingerprints["\(Self.epub)|70000"] != nil)
    }
}

/// The app's pieces of the exchange: the books' structure from real files, the baseline file.
@Suite struct ReadifyAppPartsTests {
    @Test func aLocalTextBooksStructureIsItsSpineAndCounts() throws {
        let device = FakeDevice("x")
        device.files["W/zh-vertical.epub"] = try Data(contentsOf: Fixtures.url("zh-vertical.epub"))
        device.files["W/comic.cbz"] = ReadifyTests.pattern(100)
        let text = try #require(LocalReadifyBooks(files: device).text(work: "W", path: "zh-vertical.epub"))
        #expect(text.hrefs.count == text.counts.count)
        #expect(text.hrefs.count >= 3)
        #expect(text.counts.allSatisfy { $0 > 0 })
        #expect(LocalReadifyBooks(files: device).text(work: "W", path: "comic.cbz") == nil)
    }

    @Test func theBaselineIsKeptInAFile() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("readify-\(UUID().uuidString)/readify.json")
        let store = FileReadifyBaselineStore(url: url)
        #expect(store.load() == ReadifyBaseline())
        let baseline = ReadifyBaseline(pairs: ["id": ReadifyPair(chapter: "W/a.epub", readifyTime: 5, local: "false|0|0|", localRead: 3)],
                                       fingerprints: ["W/a.epub|9": "abc"])
        store.save(baseline)
        #expect(FileReadifyBaselineStore(url: url).load() == baseline)
        store.clear()
        #expect(store.load() == ReadifyBaseline())
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

/// The exchange with the iOS library itself (LibrarySyncAdapter over a LibraryStore and a local folder) and a real
/// EPUB: a book never opened here takes Readify's position.
@Suite struct ReadifyLibraryTests {
    @Test func aBookNeverOpenedHereTakesReadifysPosition() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("readify-library-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let root = tmp.appendingPathComponent("local")
        let folder = root.appendingPathComponent("直排測試書")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let book = folder.appendingPathComponent("zh-vertical.epub")
        try Data(contentsOf: Fixtures.url("zh-vertical.epub")).write(to: book)
        let size = Int64(try Data(contentsOf: book).count)

        let store = LibraryStore(file: nil)
        let prefs = MemoryPreferenceStore()
        let adapter = LibrarySyncAdapter(store: store, preferences: prefs, allPreferences: { prefs.values }, localRoot: root,
                                         directory: tmp.appendingPathComponent("sync"))
        let server = InMemoryWebDAV()
        server.collections.insert("Readify")
        let hash = try Readify.fingerprint(of: book, length: size)
        let state: [String: Any] = [
            "schemaVersion": 1, "updatedAtMs": 1, "bookmarks": [], "deletedBookmarkIds": [],
            "books": [[
                "id": "r1", "title": "直排", "format": "EPUB", "contentType": "TEXT", "sourceFileName": "other.epub",
                "fileSizeBytes": size, "contentHash": hash, "lastChapterIndex": 1, "lastCharOffset": 400,
                "readingProgress": 0.45, "lastReadTime": 1_700_000_000_000, "isRead": false, "hasStartedReading": true,
            ]],
        ]
        server.files["Readify/sync_state.json"] = try JSONSerialization.data(withJSONObject: state)
        let dav = try WebDAVClient(baseURL: server.base, user: "reader", password: "secret", transport: server)
        let bridge = ReadifyBridge(dav: dav, folder: ["Readify"], adapter: adapter, files: adapter, books: LocalReadifyBooks(files: adapter),
                                   store: FileReadifyBaselineStore(url: tmp.appendingPathComponent("sync/readify.json")))

        let work = SyncIds.localWorkKey("直排測試書")
        let result = try await bridge.sync(works: [work])
        #expect(result.matched == 1)
        #expect(result.toBookmania == ["直排測試書/zh-vertical.epub"])
        let chapter = try #require(store.snapshot.chapters["直排測試書/zh-vertical.epub"])
        #expect(chapter.lastRead == 1_700_000_000_000)
        let position = try #require(chapter.position)
        #expect(position.spine == 1) // Readify's second chapter: the second document with text
        #expect(position.progression > 0 && position.progression < 0.3)
        // Nothing changed since: the next run does nothing either way.
        let again = try await bridge.sync(works: [work])
        #expect(again.toBookmania.isEmpty && again.toReadify.isEmpty)
    }
}

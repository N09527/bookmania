import Foundation
import Testing
@testable import BookmaniaCore

/// The source calls' types against the runtime's contract fixtures (as ExtensionProtocolTests).
@Suite(.enabled(if: ExtensionProtocolTests.haveFixtures, "the runtime's submodule is not checked out"))
struct SourceProtocolTests {
    private func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: ExtensionProtocolTests.fixtures.appendingPathComponent(name))
    }

    /// The JSON as Foundation reads it, to compare a round trip regardless of key order and whitespace.
    private func tree(_ data: Data) throws -> NSObject {
        try #require(try JSONSerialization.jsonObject(with: data) as? NSObject)
    }

    @Test func mangasPage() throws {
        let page = try JSONDecoder().decode(MangasPage.self, from: try fixture("mangas_page.json"))
        #expect(page.hasNextPage)
        #expect(page.mangas.count == 2)
        #expect(page.mangas[0].memo["mdId"] == .string("b0b721ff"))
        #expect(page.mangas[0].status == 1)
        #expect(page.mangas[1].thumbnailUrl == nil)
        #expect(!page.mangas[1].initialized)
        // Handed back to the host unchanged (the memo too).
        #expect(try tree(JSONEncoder().encode(page)) == tree(try fixture("mangas_page.json")))
    }

    @Test func mangaUpdate() throws {
        let update = try JSONDecoder().decode(MangaUpdate.self, from: try fixture("manga_update.json"))
        #expect(update.chapters.first?.chapterNumber == 1)
        #expect(update.chapters.first?.dateUpload == 1_696_118_400_000)
        #expect(update.chapters.first?.scanlator == "Official")
        #expect(try tree(JSONEncoder().encode(update)) == tree(try fixture("manga_update.json")))
    }

    @Test func pagesAndImages() throws {
        let pages = try JSONDecoder().decode([SourcePage].self, from: try fixture("pages.json"))
        #expect(pages.map(\.index) == [0, 1])
        #expect(pages[0].imageUrl == "https://cdn/1.png")
        #expect(pages[1].imageUrl == nil)
        #expect(pages[1].url == "/page/2")
        let image = try JSONDecoder().decode(ImageFile.self, from: try fixture("image_file.json"))
        #expect(image.size == 2_092_368)
        #expect(image.mimeType == "image/png")
    }

    @Test func filtersRoundTrip() throws {
        let filters = try JSONDecoder().decode([SourceFilter].self, from: try fixture("filters.json"))
        #expect(filters.count == 9)
        #expect(filters[2] == .select(name: "Status", values: ["Any", "Ongoing"], state: 1))
        guard case let .group(name, members) = filters[6] else {
            Issue.record("not a group")
            return
        }
        #expect(name == "Genres")
        #expect(members == [.tristate(name: "Romance", state: 1), .checkbox(name: "Official", state: true)])
        #expect(filters[7] == .sort(name: "Order", values: ["Latest", "Popular"], state: .init(index: 1, ascending: true)))
        if case let .sort(_, _, state) = filters[8] { #expect(state == nil) } else { Issue.record("not a sort") }
        #expect(try tree(JSONEncoder().encode(filters)) == tree(try fixture("filters.json")))
    }

    @Test func unknownFilterKindsAreHandedBack() throws {
        let json = #"[{"type":"slider","name":"Year","min":1990,"max":2026,"state":2000}]"#
        let filters = try JSONDecoder().decode([SourceFilter].self, from: Data(json.utf8))
        guard case .unknown = filters.first else {
            Issue.record("not kept as unknown")
            return
        }
        #expect(try tree(JSONEncoder().encode(filters)) == tree(Data(json.utf8)))
    }

    @Test func detailsKeepWhatTheSourceDidNotGive() {
        let listed = SourceManga(url: "w1", title: "One", thumbnailUrl: "https://t/1.png", memo: ["a": .string("1")])
        let details = SourceManga(url: "", title: "One", author: "A", description: "D", status: 2, memo: ["b": .number(2)])
        let merged = listed.updated(with: details)
        #expect(merged.url == "w1")
        #expect(merged.thumbnailUrl == "https://t/1.png")
        #expect(merged.author == "A")
        #expect(merged.status == 2)
        #expect(merged.initialized)
        #expect(merged.memo == ["a": .string("1"), "b": .number(2)])
    }

    // MARK: Source settings

    @Test func preferencesFromTheHostsExample() throws {
        let preferences = try JSONDecoder().decode([SourcePreference].self, from: try fixture("preferences.json"))
        #expect(preferences.map(\.type) == ["editText", "list", "multiSelectList", "switch", "checkBox"])
        #expect(preferences[0].stringValue == "http://10.0.0.2:5000")
        #expect(preferences[0].dialogTitle == "Address")
        #expect(preferences[1].stringValue == "lq")
        #expect(preferences[1].entry(for: "lq") == "Low")
        // Android shows a list's "%s" summary as the chosen entry.
        #expect(preferences[1].shownSummary == "Low")
        #expect(preferences[2].stringsValue == ["en", "es"])
        #expect(!preferences[2].enabled && !preferences[2].isEditable)
        #expect(preferences[3].boolValue)
        #expect(!preferences[4].visible)
        #expect(try tree(JSONEncoder().encode(preferences)) == tree(try fixture("preferences.json")))
    }

    @Test func aPreferenceWithoutAValueUsesItsDefault() throws {
        let json = #"[{"type":"switch","key":"a","visible":true,"enabled":true,"default":true},"#
            + #"{"type":"multiSelectList","key":"b","visible":true,"enabled":true,"entries":[],"entryValues":[],"default":["x"]},"#
            + #"{"type":"seekBar","key":"c","visible":true,"enabled":true,"value":3}]"#
        let preferences = try JSONDecoder().decode([SourcePreference].self, from: Data(json.utf8))
        #expect(preferences[0].boolValue)
        #expect(preferences[1].stringsValue == ["x"])
        // A kind this version does not know is shown, not changed.
        #expect(!preferences[2].isEditable)
    }

    @Test func settingAPreferenceSendsItsIndexKeyAndValue() async throws {
        let transport = RecordingTransport(replies: [
            "source.preferences": try fixture("preferences.json"),
            "source.setPreference": Data(#"{"accepted":false,"preferences":[]}"#.utf8),
        ])
        let client = ExtensionHostClient(transport: transport)
        #expect(try await client.preferences("42").count == 5)
        let result = try await client.setPreference("42", index: 3, key: "dataSaver", value: .bool(false))
        #expect(!result.accepted)
        let sent = transport.sent
        #expect(sent.map(\.method) == ["source.preferences", "source.setPreference"])
        let params = try #require(try JSONSerialization.jsonObject(with: sent[1].params) as? [String: Any])
        #expect(params["sourceId"] as? String == "42")
        #expect(params["index"] as? Int == 3)
        #expect(params["key"] as? String == "dataSaver")
        #expect(params["value"] as? Bool == false)
    }
}

import BookmaniaCore
import SwiftUI

/// More (Android's "more" tab): incognito mode, settings, statistics, backup, the WebDAV sync, the extension
/// runtime's test, about.
struct MoreView: View {
    @EnvironmentObject private var library: LibraryModel
    @State private var incognito = AppEnvironment.shared.readerPreferences.incognitoMode

    private var version: String {
        let info = Bundle.main.infoDictionary
        let name = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(name) (\(build))"
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: Binding(get: { incognito }, set: {
                        incognito = $0
                        AppEnvironment.shared.readerPreferences.incognitoMode = $0
                    })) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Incognito mode")
                                Text("incognito_help").font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "eyeglasses")
                        }
                    }
                }
                Section {
                    NavigationLink {
                        SettingsView()
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                    }
                    NavigationLink {
                        StatsView()
                    } label: {
                        Label("Statistics", systemImage: "chart.bar")
                    }
                    NavigationLink {
                        BackupView()
                    } label: {
                        Label("Backup and restore", systemImage: "arrow.up.arrow.down.circle")
                    }
                    NavigationLink {
                        SyncSettingsView()
                    } label: {
                        Label("WebDAV sync", systemImage: "arrow.triangle.2.circlepath.icloud")
                    }
                    NavigationLink {
                        ExtensionRuntimeView()
                    } label: {
                        Label("Extension runtime", systemImage: "puzzlepiece.extension")
                    }
                }
                Section("About") {
                    LabeledContent("Version", value: version)
                    Link(destination: URL(string: "https://github.com/N09527/bookmania")!) {
                        Label("Source code", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                    NavigationLink {
                        LicensesView()
                    } label: {
                        Label("Open source licenses", systemImage: "doc.text")
                    }
                }
            }
            .navigationTitle("More")
        }
    }
}

/// Settings: the app's appearance and the readers (Android's settings for these; the typesetting is in the reader's
/// own panel).
struct SettingsView: View {
    @AppStorage(AppSettingsKeys.theme) private var theme = 0
    @State private var prefs = Prefs()

    /// The reader preferences, copied in and written back on each change.
    private struct Prefs {
        var readerTheme: Int
        var navigation: Int
        var inverted: TapNavigation.Invert
        var keepScreenOn: Bool
        var textPageTurn: String
        var textGutter: Bool
        var pagerCurl: Bool
        var pagerGutter: Bool
        var readingMode: Int
        var pageLayout: Int

        init() {
            let p = AppEnvironment.shared.readerPreferences
            readerTheme = p.readerTheme
            navigation = p.navigationModePager
            inverted = p.pagerNavInverted
            keepScreenOn = p.keepScreenOn
            textPageTurn = p.textPageTurn
            textGutter = p.textGutterShadow
            pagerCurl = p.pagerCurl
            pagerGutter = p.pagerGutterShadow
            readingMode = p.defaultReadingMode
            pageLayout = p.pageLayout
        }

        func save() {
            let p = AppEnvironment.shared.readerPreferences
            p.readerTheme = readerTheme
            p.navigationModePager = navigation
            p.pagerNavInverted = inverted
            p.keepScreenOn = keepScreenOn
            p.textPageTurn = textPageTurn
            p.textGutterShadow = textGutter
            p.pagerCurl = pagerCurl
            p.pagerGutterShadow = pagerGutter
            p.defaultReadingMode = readingMode
            p.pageLayout = pageLayout
        }
    }

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("App theme", selection: $theme) {
                    Text("Follow system theme").tag(0)
                    Text("Light theme").tag(1)
                    Text("Dark theme").tag(2)
                }
            }
            Section("Reader") {
                Picker("Background color", selection: $prefs.readerTheme) {
                    Text("White").tag(0)
                    Text("Gray").tag(4)
                    Text("Black").tag(1)
                    Text("Automatic (by theme)").tag(2)
                }
                Picker("Tap zones", selection: $prefs.navigation) {
                    Text("Default").tag(0)
                    Text("L shaped").tag(1)
                    Text("Kindle-ish").tag(2)
                    Text("Edge").tag(3)
                    Text("Right and left").tag(4)
                    Text("Disabled").tag(5)
                }
                Picker("Invert tapping", selection: $prefs.inverted) {
                    Text("None").tag(TapNavigation.Invert.none)
                    Text("Horizontally").tag(TapNavigation.Invert.horizontal)
                    Text("Vertically").tag(TapNavigation.Invert.vertical)
                    Text("Both axes").tag(TapNavigation.Invert.both)
                }
                Toggle("Keep screen on", isOn: $prefs.keepScreenOn)
            }
            Section {
                Picker("Page turn animation", selection: $prefs.textPageTurn) {
                    Text("None").tag(ReaderPreferences.pageTurnNone)
                    Text("Slide").tag(ReaderPreferences.pageTurnSlide)
                    Text("Curl").tag(ReaderPreferences.pageTurnCurl)
                }
                Toggle("Gutter shadow", isOn: $prefs.textGutter)
            } header: {
                Text("Text reader")
            } footer: {
                Text("text_reader_settings_help")
            }
            Section("Image reader") {
                Picker("Reading mode", selection: $prefs.readingMode) {
                    Text("Paged (left to right)").tag(ReaderPreferences.ReadingMode.leftToRight)
                    Text("Paged (right to left)").tag(ReaderPreferences.ReadingMode.rightToLeft)
                    Text("Paged (vertical)").tag(ReaderPreferences.ReadingMode.vertical)
                    Text("Long strip").tag(ReaderPreferences.ReadingMode.webtoon)
                }
                Picker("Page layout", selection: $prefs.pageLayout) {
                    Text("Single page").tag(0)
                    Text("Double pages").tag(1)
                    Text("Automatic (based on orientation)").tag(2)
                }
                Toggle(isOn: $prefs.pagerCurl) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Page curl")
                        Text("bookmania_page_curl_summary").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle(isOn: $prefs.pagerGutter) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Gutter shadow")
                        Text("bookmania_gutter_shadow_summary").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Settings")
        .onChange(of: prefsKey) { prefs.save() }
    }

    /// Everything the form edits, so one change handler writes them back.
    private var prefsKey: String {
        "\(prefs.readerTheme)|\(prefs.navigation)|\(prefs.inverted.rawValue)|\(prefs.keepScreenOn)|\(prefs.textPageTurn)|" +
            "\(prefs.textGutter)|\(prefs.pagerCurl)|\(prefs.pagerGutter)|\(prefs.readingMode)|\(prefs.pageLayout)"
    }
}

/// Statistics of the library (Android's stats screen): the works in the library, local and online (E-5), and their
/// chapters.
struct StatsView: View {
    @EnvironmentObject private var library: LibraryModel

    var body: some View {
        let state = library.state
        let inLibrary = (library.works.map { LibraryQuery.item($0, state) } + library.online.map { LibraryQuery.item($0, state) })
            .filter { $0.state.favorite }
        let total = inLibrary.reduce(0) { $0 + $1.total }
        let read = inLibrary.reduce(0) { $0 + $1.readCount }
        let bookmarks = inLibrary.reduce(0) { $0 + $1.bookmarks }
        let completed = inLibrary.filter { $0.work.status == 2 }.count
        let started = inLibrary.filter { $0.readCount > 0 }.count
        let online = inLibrary.filter { $0.work.online != nil }.count
        let duration = state.chapters.values.reduce(Int64(0)) { $0 + $1.readDuration }
        List {
            Section("Library") {
                LabeledContent("Works in the library", value: "\(inLibrary.count)")
                LabeledContent("Works in the local source", value: "\(library.works.count)")
                if online > 0 {
                    LabeledContent("Works of online sources in the library", value: "\(online)")
                }
                LabeledContent("Completed works", value: "\(completed)")
                LabeledContent("Works started", value: "\(started)")
            }
            Section("Chapters") {
                LabeledContent("Total chapters", value: "\(total)")
                LabeledContent("Chapters read", value: "\(read)")
                LabeledContent("Unread", value: "\(total - read)")
                LabeledContent("Bookmarked", value: "\(bookmarks)")
            }
            Section {
                LabeledContent("Read duration", value: Duration.milliseconds(duration).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
            } footer: {
                Text("read_duration_info")
            }
            if !library.categories.isEmpty {
                Section("Categories") {
                    ForEach(library.categories) { category in
                        LabeledContent(category.name, value: "\(inLibrary.filter { $0.state.categoryIds.contains(category.id) }.count)")
                    }
                }
            }
        }
        .navigationTitle("Statistics")
    }
}

/// Bookmania's license and the notices of the code it includes; in builds with the extension runtime (E-1), also the
/// licences of the embedded Java VM, the extension host and its libraries (RuntimeLicenses).
struct LicensesView: View {
    private struct Notice: Identifiable {
        let id: String
        let title: String
        let text: String
    }

    private var notices: [Notice] {
        [
            Notice(id: "bookmania", title: "Bookmania (Apache License 2.0)", text: Self.resource("LICENSE")),
            Notice(id: "foliate-js", title: "foliate-js (MIT License)", text: Self.resource("NOTICE-foliate-js", ext: "txt")),
        ]
    }

    private let runtime = RuntimeLicenses.bundled

    private static func resource(_ name: String, ext: String? = nil) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: ext),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return "" }
        return text
    }

    var body: some View {
        List {
            Section {
                ForEach(notices) { notice in
                    NavigationLink(notice.title) {
                        LicenseTextView(title: notice.title, facts: [], texts: [(title: "", text: notice.text)])
                    }
                }
            }
            if let runtime {
                Section {
                    ForEach(runtime.components) { component in
                        NavigationLink {
                            LicenseTextView(title: component.name, facts: Self.facts(of: component),
                                            texts: RuntimeLicenses.texts(of: component.files))
                        } label: {
                            TitleAndSubtitle(title: component.name, subtitle: component.license)
                        }
                    }
                    NavigationLink("Java runtime image notices") {
                        List(runtime.modules) { module in
                            NavigationLink(module.id) {
                                LicenseTextView(title: module.id, facts: [], texts: RuntimeLicenses.texts(of: module.files))
                            }
                        }
                        .navigationTitle("Java runtime image notices")
                    }
                    NavigationLink {
                        List(runtime.libraries) { library in
                            NavigationLink {
                                LicenseTextView(title: library.name, facts: Self.facts(of: library),
                                                texts: runtime.texts(of: library))
                            } label: {
                                TitleAndSubtitle(title: "\(library.group):\(library.name)",
                                                 subtitle: "\(library.version) · \(library.usedUnder)")
                            }
                        }
                        .navigationTitle("Extension host libraries")
                    } label: {
                        LabeledContent("Extension host libraries", value: "\(runtime.libraries.count)")
                    }
                } header: {
                    Text("Extension runtime")
                } footer: {
                    Text("runtime_licenses_help")
                }
            }
        }
        .navigationTitle("Open source licenses")
    }

    private static func facts(of component: RuntimeLicenses.Component) -> [(String, String)] {
        [
            ("Version", component.version),
            ("License", component.license),
            ("Offered under", component.declared),
            ("Included as", component.linking),
            ("Source code", component.url),
        ]
    }

    private static func facts(of library: RuntimeLicenses.Library) -> [(String, String)] {
        var facts: [(String, String)] = [
            ("licenses_library", "\(library.group):\(library.name)"),
            ("Version", library.version),
            ("License", library.declared),
            ("Used under", library.usedUnder),
        ]
        if let source = library.sourceCode {
            facts.append(("Source code", source))
        }
        return facts
    }
}

private struct TitleAndSubtitle: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// A licence page: a few facts (label and value), then the licence texts, each under its file name.
private struct LicenseTextView: View {
    let title: String
    let facts: [(String, String)]
    let texts: [(title: String, text: String)]

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(Array(facts.enumerated()), id: \.offset) { _, fact in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(LocalizedStringKey(fact.0)).font(.caption).foregroundStyle(.secondary)
                        Text(fact.1).font(.footnote).textSelection(.enabled)
                    }
                }
                ForEach(Array(texts.enumerated()), id: \.offset) { _, entry in
                    VStack(alignment: .leading, spacing: 4) {
                        if !entry.title.isEmpty {
                            Text(entry.title).font(.caption.bold()).foregroundStyle(.secondary)
                        }
                        Text(entry.text).font(.footnote.monospaced()).textSelection(.enabled)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

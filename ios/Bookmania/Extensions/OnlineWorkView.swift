import BookmaniaCore
import SwiftUI
import UIKit

/// A work of a source (E-4, E-5): its details and chapters from the source, added to the library or not, its chapters'
/// read state and progress, and its chapters opened in the online reader.
struct OnlineWorkView: View {
    let sourceId: String
    let sourceName: String
    @EnvironmentObject private var library: LibraryModel
    @State private var work: SourceManga
    @State private var chapters: [SourceChapter] = []
    @State private var loading = false
    @State private var error: String?
    @State private var reading: SourceChapter?
    @State private var pickCategories = false
    @State private var confirmRemove = false

    init(sourceId: String, sourceName: String, work: SourceManga) {
        self.sourceId = sourceId
        self.sourceName = sourceName
        _work = State(initialValue: work)
    }

    private var key: String { OnlineKeys.work(sourceId, work.url) }

    /// The work as it is kept: what the source said last, and the chapters listed then.
    private var current: OnlineWork {
        OnlineWork(sourceId: sourceId, sourceName: sourceName, manga: work, chapters: chapters,
                   lastUpdate: library.onlineWork(key)?.lastUpdate ?? 0)
    }

    private var inLibrary: Bool { library.workState(key).favorite }

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 16) {
                    SourceCover(sourceId: sourceId, url: work.thumbnailUrl).frame(width: 110)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: work.title).font(.headline)
                        if let author = work.author, !author.isEmpty {
                            Text(verbatim: author).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let artist = work.artist, !artist.isEmpty, artist != work.author {
                            Text(verbatim: artist).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Text(Self.status(work.status)).font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: sourceName).font(.caption).foregroundStyle(.secondary)
                    }
                }
                actions
                if let description = work.description, !description.isEmpty {
                    Text(verbatim: description).font(.callout)
                }
                if let genre = work.genre, !genre.isEmpty {
                    Text(verbatim: genre).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                if loading && chapters.isEmpty {
                    ProgressView()
                } else if let error, chapters.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(verbatim: error).font(.callout)
                        Button("Try again") { Task { await load() } }
                    }
                }
                ForEach(chapters) { chapter in
                    chapterRow(chapter)
                }
            } header: {
                Text(String(format: NSLocalizedString("online_chapters_count", comment: ""), chapters.count))
            }
        }
        .navigationTitle(Text(verbatim: work.title))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task {
            if chapters.isEmpty {
                // What is kept shows at once; the source is asked again.
                if let kept = library.onlineWork(key) {
                    work = work.updated(with: kept.manga)
                    chapters = kept.chapters
                }
                await load()
            }
        }
        .fullScreenCover(item: $reading) { chapter in
            OnlineReaderView(sourceId: sourceId, sourceName: sourceName, work: work, chapter: chapter, chapters: chapters)
                .environmentObject(library)
        }
        .sheet(isPresented: $pickCategories) {
            CategoryPickerView(work: .online(current), adding: !inLibrary).environmentObject(library)
        }
        .confirmationDialog(Text("Remove from library"), isPresented: $confirmRemove) {
            Button("Remove from library", role: .destructive) { library.removeFromLibrary(.online(current)) }
        }
    }

    private var actions: some View {
        HStack(spacing: 12) {
            if inLibrary {
                Button {
                    confirmRemove = true
                } label: {
                    Label("In library", systemImage: "heart.fill")
                }
                .buttonStyle(.bordered)
                if !library.categories.isEmpty {
                    Button {
                        pickCategories = true
                    } label: {
                        Label("Categories", systemImage: "tag")
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                Button {
                    if library.categories.isEmpty {
                        library.addToLibrary(.online(current), categories: [])
                    } else {
                        pickCategories = true
                    }
                } label: {
                    Label("Add to library", systemImage: "heart")
                }
                .buttonStyle(.bordered)
            }
            Spacer()
            if let next = OnlineProgress.next(current, in: library.state) {
                Button {
                    reading = next
                } label: {
                    Label("Read", systemImage: "play.fill")
                }
                .buttonStyle(.borderedProminent)
            }
        }
    }

    private func chapterRow(_ chapter: SourceChapter) -> some View {
        let state = library.chapterState(OnlineKeys.chapter(sourceId, chapter.url))
        return Button {
            reading = chapter
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: chapter.name).foregroundStyle(state.read ? Color.secondary : Color.primary)
                HStack(spacing: 8) {
                    if chapter.dateUpload > 0 {
                        Text(Date(timeIntervalSince1970: Double(chapter.dateUpload) / 1000), style: .date)
                    }
                    if let scanlator = chapter.scanlator, !scanlator.isEmpty {
                        Text(verbatim: scanlator)
                    }
                    if !state.read && state.lastPageRead > 0 {
                        Text(String(format: NSLocalizedString("Page %lld", comment: ""), state.lastPageRead + 1))
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .swipeActions(edge: .leading) {
            Button(state.read ? "Mark as unread" : "Mark as read") { setRead(chapter, !state.read) }
                .tint(.accentColor)
        }
    }

    private func setRead(_ chapter: SourceChapter, _ read: Bool) {
        // Kept, so that the state shows in the library and Recents.
        AppEnvironment.shared.online.put(current)
        AppEnvironment.shared.library.updateChapter(OnlineKeys.chapter(sourceId, chapter.url)) { c in
            c.read = read
            if !read {
                c.lastPageRead = 0
                c.pagesLeft = 0
            }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            try await ExtensionRuntime.shared.start()
            let update = try await ExtensionRuntime.shared.client.mangaUpdate(sourceId, manga: work, chapters: chapters)
            work = work.updated(with: update.manga)
            chapters = update.chapters
            error = nil
            library.sourceUpdated(current)
        } catch {
            self.error = ExtensionsModel.describe(error)
        }
    }

    static func status(_ value: Int) -> LocalizedStringKey {
        switch value {
        case 1: return "Ongoing"
        case 2: return "Completed"
        case 3: return "Licensed"
        case 4: return "Publishing finished"
        case 5: return "Cancelled"
        case 6: return "On hiatus"
        default: return "Unknown status"
        }
    }
}

/// A chapter of a source, page by page (E-4): the source lists its pages, and the host downloads each image with the
/// source's client. Pages turn by swiping; Next chapter at the end. The page read is kept as for local chapters (E-5):
/// the chapter opens again where it was left, and is read at its last page.
struct OnlineReaderView: View {
    let sourceId: String
    let sourceName: String
    let work: SourceManga
    let chapters: [SourceChapter]
    @State private var chapter: SourceChapter
    @State private var pages: [SourcePage] = []
    @State private var index = 0
    @State private var error: String?
    @State private var showsControls = true
    @Environment(\.dismiss) private var dismiss

    init(sourceId: String, sourceName: String, work: SourceManga, chapter: SourceChapter, chapters: [SourceChapter]) {
        self.sourceId = sourceId
        self.sourceName = sourceName
        self.work = work
        self.chapters = chapters
        _chapter = State(initialValue: chapter)
    }

    /// Chapters are listed newest first: the next one to read is the one before in the list.
    private var nextChapter: SourceChapter? {
        guard let position = chapters.firstIndex(of: chapter), position > 0 else { return nil }
        return chapters[position - 1]
    }

    private var kept: OnlineWork {
        OnlineWork(sourceId: sourceId, sourceName: sourceName, manga: work, chapters: chapters,
                   lastUpdate: AppEnvironment.shared.online.work(OnlineKeys.work(sourceId, work.url))?.lastUpdate ?? 0)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let error {
                VStack(spacing: 12) {
                    Text(verbatim: error).foregroundStyle(.white).multilineTextAlignment(.center)
                    Button("Try again") { Task { await load() } }
                }
                .padding()
            } else if pages.isEmpty {
                ProgressView().tint(.white)
            } else {
                TabView(selection: $index) {
                    ForEach(pages) { page in
                        OnlinePageView(sourceId: sourceId, page: page)
                            .tag(page.index)
                    }
                    if nextChapter != nil {
                        VStack(spacing: 16) {
                            Text("End of the chapter").foregroundStyle(.white)
                            Button("Next chapter") {
                                if let next = nextChapter {
                                    chapter = next
                                    Task { await load() }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .tag(pages.count)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .onTapGesture { showsControls.toggle() }
                .onChange(of: index) { _, page in save(page) }
            }
            if showsControls {
                VStack {
                    HStack {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark").padding(10)
                        }
                        .accessibilityLabel(Text("Close"))
                        VStack(alignment: .leading) {
                            Text(verbatim: work.title).font(.caption).lineLimit(1)
                            Text(verbatim: chapter.name).font(.footnote.bold()).lineLimit(1)
                        }
                        Spacer()
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal)
                    .background(.black.opacity(0.6))
                    Spacer()
                    if !pages.isEmpty {
                        Text(verbatim: "\(min(index, pages.count - 1) + 1) / \(pages.count)")
                            .font(.footnote.monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(.black.opacity(0.6), in: Capsule())
                            .padding(.bottom)
                            .accessibilityIdentifier("online_reader_page")
                    }
                }
            }
        }
        .statusBarHidden(!showsControls)
        .task {
            // The other devices' progress first (at most 5 seconds), as for local chapters.
            await SyncService.shared.pullBeforeReading(online: kept)
            await load()
        }
        .onDisappear { SyncService.shared.pushAfterReading(online: kept) }
    }

    private func load() async {
        pages = []
        index = 0
        error = nil
        do {
            try await ExtensionRuntime.shared.start()
            let list = try await ExtensionRuntime.shared.client.pages(sourceId, chapter: chapter)
            if list.isEmpty {
                error = NSLocalizedString("online_no_pages", comment: "")
            }
            // Where the chapter was left, unless it was read to the end.
            let state = AppEnvironment.shared.library.chapter(OnlineKeys.chapter(sourceId, chapter.url))
            let start = state.read ? 0 : min(state.lastPageRead, max(0, list.count - 1))
            pages = list
            index = start
            save(start)
        } catch {
            self.error = ExtensionsModel.describe(error)
        }
    }

    /// The page shown, as the chapter's progress; the work is kept (for Recents) with it.
    private func save(_ page: Int) {
        guard !pages.isEmpty, page < pages.count else { return }
        let env = AppEnvironment.shared
        env.online.put(kept)
        OnlineProgress.save(env.library, chapterKey: OnlineKeys.chapter(sourceId, chapter.url), page: page,
                            pageCount: pages.count, now: nowMillis(), incognito: env.readerPreferences.incognitoMode)
    }
}

/// One page's image, downloaded by the host when the page is shown.
private struct OnlinePageView: View {
    let sourceId: String
    let page: SourcePage
    @State private var image: UIImage?
    @State private var failed: String?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
            } else if let failed {
                VStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle")
                    Text(verbatim: failed).font(.caption).multilineTextAlignment(.center)
                    Button("Try again") { Task { await load() } }
                }
                .foregroundStyle(.white)
                .padding()
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await load() }
    }

    private func load() async {
        failed = nil
        do {
            let file = try await ExtensionRuntime.shared.client.fetchImage(sourceId, page: page)
            let loaded = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                defer { try? FileManager.default.removeItem(atPath: file.path) }
                return UIImage(contentsOfFile: file.path)
            }.value
            if let loaded {
                image = loaded
            } else {
                failed = NSLocalizedString("online_image_unreadable", comment: "")
            }
        } catch {
            failed = ExtensionsModel.describe(error)
        }
    }
}

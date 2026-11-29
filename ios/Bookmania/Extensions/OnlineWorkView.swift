import BookmaniaCore
import SwiftUI
import UIKit

/// A work of a source (E-4): its details and chapters from the source, and its chapters opened in the online reader.
/// Not yet in the library (E-5).
struct OnlineWorkView: View {
    let source: ExtensionSource
    @State private var work: SourceManga
    @State private var chapters: [SourceChapter] = []
    @State private var loading = false
    @State private var error: String?
    @State private var reading: SourceChapter?

    init(source: ExtensionSource, work: SourceManga) {
        self.source = source
        _work = State(initialValue: work)
    }

    var body: some View {
        List {
            Section {
                HStack(alignment: .top, spacing: 16) {
                    SourceCover(sourceId: source.id, url: work.thumbnailUrl).frame(width: 110)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: work.title).font(.headline)
                        if let author = work.author, !author.isEmpty {
                            Text(verbatim: author).font(.subheadline).foregroundStyle(.secondary)
                        }
                        if let artist = work.artist, !artist.isEmpty, artist != work.author {
                            Text(verbatim: artist).font(.subheadline).foregroundStyle(.secondary)
                        }
                        Text(Self.status(work.status)).font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: source.name).font(.caption).foregroundStyle(.secondary)
                    }
                }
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
                    Button {
                        reading = chapter
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: chapter.name).foregroundStyle(.primary)
                            HStack(spacing: 8) {
                                if chapter.dateUpload > 0 {
                                    Text(Date(timeIntervalSince1970: Double(chapter.dateUpload) / 1000), style: .date)
                                }
                                if let scanlator = chapter.scanlator, !scanlator.isEmpty {
                                    Text(verbatim: scanlator)
                                }
                            }
                            .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text(String(format: NSLocalizedString("online_chapters_count", comment: ""), chapters.count))
            }
        }
        .navigationTitle(Text(verbatim: work.title))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { if chapters.isEmpty { await load() } }
        .fullScreenCover(item: $reading) { chapter in
            OnlineReaderView(source: source, work: work, chapter: chapter, chapters: chapters)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            try await ExtensionRuntime.shared.start()
            let update = try await ExtensionRuntime.shared.client.mangaUpdate(source.id, manga: work)
            work = work.updated(with: update.manga)
            chapters = update.chapters
            error = nil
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
/// source's client. Pages turn by swiping or tapping the sides; Next chapter at the end.
struct OnlineReaderView: View {
    let source: ExtensionSource
    let work: SourceManga
    let chapters: [SourceChapter]
    @State private var chapter: SourceChapter
    @State private var pages: [SourcePage] = []
    @State private var index = 0
    @State private var error: String?
    @State private var showsControls = true
    @Environment(\.dismiss) private var dismiss

    init(source: ExtensionSource, work: SourceManga, chapter: SourceChapter, chapters: [SourceChapter]) {
        self.source = source
        self.work = work
        self.chapters = chapters
        _chapter = State(initialValue: chapter)
    }

    /// Chapters are listed newest first: the next one to read is the one before in the list.
    private var nextChapter: SourceChapter? {
        guard let position = chapters.firstIndex(of: chapter), position > 0 else { return nil }
        return chapters[position - 1]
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
                        OnlinePageView(sourceId: source.id, page: page)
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
        .task { await load() }
    }

    private func load() async {
        pages = []
        index = 0
        error = nil
        do {
            try await ExtensionRuntime.shared.start()
            let list = try await ExtensionRuntime.shared.client.pages(source.id, chapter: chapter)
            if list.isEmpty {
                error = NSLocalizedString("online_no_pages", comment: "")
            }
            pages = list
        } catch {
            self.error = ExtensionsModel.describe(error)
        }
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

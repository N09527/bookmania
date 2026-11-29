import BookmaniaCore
import CryptoKit
import SwiftUI
import UIKit

/// A source's works (E-3), as Android's browse screen: popular or latest, or a search with the source's filters, a
/// page at a time as the list scrolls.
@MainActor
final class SourceBrowseModel: ObservableObject {
    enum Listing: Hashable {
        case popular, latest
        case search(String)
    }

    let source: ExtensionSource
    @Published private(set) var listing: Listing = .popular
    @Published private(set) var works: [SourceManga] = []
    @Published private(set) var loading = false
    @Published private(set) var hasNextPage = true
    @Published var error: String?
    /// The source's filters as the user set them (nil until they are loaded).
    @Published var filters: [SourceFilter]?
    private var page = 0
    private var generation = 0

    init(source: ExtensionSource) {
        self.source = source
    }

    private var client: ExtensionHostClient { ExtensionRuntime.shared.client }

    func show(_ listing: Listing) async {
        self.listing = listing
        generation += 1
        works = []
        page = 0
        hasNextPage = true
        error = nil
        await loadMore()
    }

    /// The next page of the listing, unless one is loading or there is none.
    func loadMore() async {
        guard !loading, hasNextPage else { return }
        loading = true
        let current = generation
        let next = page + 1
        do {
            try await ExtensionRuntime.shared.start()
            let result: MangasPage
            switch listing {
            case .popular: result = try await client.popular(source.id, page: next)
            case .latest: result = try await client.latest(source.id, page: next)
            case let .search(query): result = try await client.search(source.id, page: next, query: query, filters: filters)
            }
            guard current == generation else { return }
            // A source can list a work twice across pages; it is shown once.
            let known = Set(works.map(\.url))
            works += result.mangas.filter { !known.contains($0.url) }
            page = next
            hasNextPage = result.hasNextPage && !result.mangas.isEmpty
        } catch {
            guard current == generation else { return }
            self.error = ExtensionsModel.describe(error)
            hasNextPage = false
        }
        if current == generation { loading = false }
    }

    func loadFilters() async {
        guard filters == nil else { return }
        do {
            try await ExtensionRuntime.shared.start()
            filters = try await client.filters(source.id)
        } catch {
            self.error = ExtensionsModel.describe(error)
        }
    }

    func resetFilters() async {
        filters = nil
        await loadFilters()
    }
}

struct SourceBrowseView: View {
    @StateObject private var model: SourceBrowseModel
    @StateObject private var settings: SourcePreferencesModel
    @State private var query = ""
    @State private var showingFilters = false
    @State private var showingSettings = false

    init(source: ExtensionSource) {
        _model = StateObject(wrappedValue: SourceBrowseModel(source: source))
        _settings = StateObject(wrappedValue: SourcePreferencesModel(source: source))
    }

    var body: some View {
        // Pinching the covers resizes the grid (CoverGridScrollView; the same setting as the library's).
        CoverGridScrollView { columns in
            LazyVGrid(columns: columns, spacing: CoverGrid.rowSpacing) {
                ForEach(model.works) { work in
                    NavigationLink {
                        OnlineWorkView(sourceId: model.source.id, sourceName: model.source.name, work: work)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            SourceCover(sourceId: model.source.id, url: work.thumbnailUrl)
                            Text(verbatim: work.title).font(.caption).lineLimit(2).foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if work == model.works.last { Task { await model.loadMore() } }
                    }
                }
            }
            .padding()
            if model.loading {
                ProgressView().padding()
            }
        }
        .overlay {
            if let error = model.error, model.works.isEmpty {
                ContentUnavailableView {
                    Label("Could not load", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(verbatim: error)
                } actions: {
                    Button("Try again") { Task { await model.show(model.listing) } }
                }
            } else if !model.loading && model.works.isEmpty && !model.hasNextPage {
                ContentUnavailableView("No results", systemImage: "magnifyingglass")
            }
        }
        .navigationTitle(Text(verbatim: model.source.name))
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always))
        .onSubmit(of: .search) {
            Task { await model.show(.search(query.trimmingCharacters(in: .whitespaces))) }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Listing", selection: Binding(get: { model.listing }, set: { value in Task { await model.show(value) } })) {
                        Text("Popular").tag(SourceBrowseModel.Listing.popular)
                        if model.source.supportsLatest {
                            Text("Latest").tag(SourceBrowseModel.Listing.latest)
                        }
                    }
                    Button("Filter", systemImage: "line.3.horizontal.decrease") { showingFilters = true }
                    if model.source.isConfigurable {
                        Button("Settings", systemImage: "gearshape") { showingSettings = true }
                    }
                } label: {
                    Label("Listing", systemImage: "ellipsis.circle")
                }
            }
        }
        .sheet(isPresented: $showingFilters) {
            NavigationStack {
                SourceFiltersView(model: model) {
                    showingFilters = false
                    Task { await model.show(.search(query.trimmingCharacters(in: .whitespaces))) }
                }
            }
        }
        .sheet(isPresented: $showingSettings, onDismiss: {
            // A setting the source took can change what it lists (a server, a language).
            if settings.takeChanged() { Task { await model.show(model.listing) } }
        }) {
            NavigationStack {
                SourcePreferencesView(model: settings)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showingSettings = false }
                        }
                    }
            }
        }
        .task {
            if model.works.isEmpty && model.error == nil { await model.show(.popular) }
        }
    }
}

/// A work's cover from its source: downloaded by the host with the source's client (the headers some sites require),
/// kept in memory while the app runs and in the caches folder, so that the library shows it without the runtime.
/// When it is not kept and the runtime is not running, the placeholder shows.
struct SourceCover: View {
    let sourceId: String
    let url: String?
    @State private var image: UIImage?

    private static let cache = NSCache<NSString, UIImage>()

    private static func file(_ key: String) -> URL {
        let name = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("online-covers", isDirectory: true).appendingPathComponent(name)
    }

    var body: some View {
        ZStack {
            Rectangle().fill(Color(uiColor: .secondarySystemBackground))
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "book.closed").font(.title).foregroundStyle(.secondary)
            }
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: url) {
            guard let url, !url.isEmpty else { return }
            let key = "\(sourceId) \(url)"
            if let cached = Self.cache.object(forKey: key as NSString) {
                image = cached
                return
            }
            let disk = Self.file(key)
            if let loaded = await Task.detached(priority: .utility, operation: { () -> UIImage? in
                (try? Data(contentsOf: disk)).flatMap(UIImage.init(data:))
            }).value {
                Self.cache.setObject(loaded, forKey: key as NSString)
                image = loaded
                return
            }
            guard ExtensionRuntime.shared.isRunning,
                  let file = try? await ExtensionRuntime.shared.client.fetchCover(sourceId, url: url) else { return }
            let loaded = await Task.detached(priority: .utility) { () -> UIImage? in
                defer { try? FileManager.default.removeItem(atPath: file.path) }
                guard let data = try? Data(contentsOf: URL(fileURLWithPath: file.path)), let image = UIImage(data: data) else {
                    return nil
                }
                try? FileManager.default.createDirectory(at: disk.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: disk, options: .atomic)
                return image
            }.value
            if let loaded {
                Self.cache.setObject(loaded, forKey: key as NSString)
                image = loaded
            }
        }
    }
}

/// The source's search filters, as Tachiyomi's filter sheet: Search applies them (with the search text).
struct SourceFiltersView: View {
    @ObservedObject var model: SourceBrowseModel
    let apply: () -> Void

    var body: some View {
        Group {
            if let filters = model.filters {
                Form {
                    ForEach(Array(filters.enumerated()), id: \.offset) { index, _ in
                        FilterRow(filter: Binding(get: { model.filters?[index] ?? filters[index] },
                                                  set: { model.filters?[index] = $0 }))
                    }
                }
                .overlay {
                    if filters.isEmpty {
                        ContentUnavailableView("No filters", systemImage: "line.3.horizontal.decrease")
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle("Filter")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Reset") { Task { await model.resetFilters() } }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Search", action: apply)
            }
        }
        .task { await model.loadFilters() }
    }
}

/// One filter, and a group's members.
private struct FilterRow: View {
    @Binding var filter: SourceFilter

    var body: some View {
        switch filter {
        case let .header(name):
            Text(verbatim: name).font(.headline)
        case .separator:
            Divider()
        case let .select(name, values, state):
            Picker(selection: Binding(get: { state }, set: { filter = .select(name: name, values: values, state: $0) })) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    Text(verbatim: value).tag(index)
                }
            } label: {
                Text(verbatim: name)
            }
        case let .text(name, state):
            TextField(text: Binding(get: { state }, set: { filter = .text(name: name, state: $0) })) {
                Text(verbatim: name)
            }
        case let .checkbox(name, state):
            Toggle(isOn: Binding(get: { state }, set: { filter = .checkbox(name: name, state: $0) })) {
                Text(verbatim: name)
            }
        case let .tristate(name, state):
            Button {
                filter = .tristate(name: name, state: (state + 1) % 3)
            } label: {
                HStack {
                    Text(verbatim: name).foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: state == 1 ? "checkmark.square.fill" : state == 2 ? "xmark.square.fill" : "square")
                        .foregroundStyle(state == 2 ? Color.red : Color.accentColor)
                        .accessibilityLabel(Text(LocalizedStringKey(state == 1 ? "Included" : state == 2 ? "Excluded" : "Ignored")))
                }
            }
        case let .group(name, members):
            DisclosureGroup {
                ForEach(Array(members.enumerated()), id: \.offset) { index, _ in
                    FilterRow(filter: Binding(get: {
                        if case let .group(_, current) = filter, index < current.count { return current[index] }
                        return members[index]
                    }, set: { value in
                        if case let .group(groupName, current) = filter, index < current.count {
                            var changed = current
                            changed[index] = value
                            filter = .group(name: groupName, state: changed)
                        }
                    }))
                }
            } label: {
                Text(verbatim: name)
            }
        case let .sort(name, values, state):
            Picker(selection: Binding(get: { state?.index ?? -1 }, set: { index in
                filter = .sort(name: name, values: values, state: .init(index: index, ascending: state?.ascending ?? false))
            })) {
                ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                    Text(verbatim: value).tag(index)
                }
            } label: {
                Text(verbatim: name)
            }
            if let state {
                Toggle("Ascending", isOn: Binding(get: { state.ascending }, set: {
                    filter = .sort(name: name, values: values, state: .init(index: state.index, ascending: $0))
                }))
            }
        case .unknown:
            EmptyView()
        }
    }
}

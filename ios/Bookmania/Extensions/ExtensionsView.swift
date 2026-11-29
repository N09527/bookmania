import BookmaniaCore
import SwiftUI
import UIKit

/// Browse › Extensions (E-2): the installed extensions (update, trust, uninstall) and what the repos offer (install),
/// as Android's extensions screen. The extension runtime starts when this screen opens.
struct ExtensionsView: View {
    @ObservedObject private var model = ExtensionsModel.shared
    @State private var search = ""
    @State private var trusting: InstalledExtension?
    @State private var removing: InstalledExtension?
    /// The model's messages are shown by the screen on top (this one or Repos), once.
    @State private var visible = false

    var body: some View {
        content
            .navigationTitle("Extensions")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        ReposView()
                    } label: {
                        Label("Repos", systemImage: "shippingbox")
                    }
                }
            }
            .task { await model.load() }
            .onAppear { visible = true }
            .onDisappear { visible = false }
            .modifier(MessageAlert(model: model, visible: visible))
            .alert(Text("Trust this extension?"), isPresented: Binding(get: { trusting != nil }, set: { if !$0 { trusting = nil } }),
                   presenting: trusting) { item in
                Button("Trust") { Task { await model.trust(item) } }
                Button("Cancel", role: .cancel) {}
            } message: { item in
                Text(String(format: NSLocalizedString("extensions_trust_message", comment: ""), item.name,
                            item.signatureHash ?? "?"))
            }
            .confirmationDialog(Text("Uninstall this extension?"), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible, presenting: removing) { item in
                Button("Uninstall", role: .destructive) { Task { await model.uninstall(item) } }
            } message: { item in
                Text(verbatim: item.name)
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .notIncluded:
            ContentUnavailableView {
                Label("Extensions", systemImage: "puzzlepiece.extension")
            } description: {
                Text("extension_runtime_not_included")
            }
        case .idle, .starting:
            VStack(spacing: 12) {
                ProgressView()
                Text("extensions_starting").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding()
        case let .failed(reason):
            ContentUnavailableView {
                Label("The extension runtime did not start", systemImage: "exclamationmark.triangle")
            } description: {
                Text(verbatim: reason)
            } actions: {
                Button("Try again") { Task { await model.load() } }
            }
        case .ready:
            list
        }
    }

    private var list: some View {
        let query = search.trimmingCharacters(in: .whitespaces)
        let matches: (String) -> Bool = { query.isEmpty || $0.range(of: query, options: [.caseInsensitive, .widthInsensitive]) != nil }
        let installed = model.installed.filter { matches($0.name) }
        let offers = model.installable.filter { matches($0.name) }
        return List {
            if model.repos.isEmpty {
                Section {
                    NavigationLink {
                        ReposView()
                    } label: {
                        Label("Add a repo", systemImage: "plus")
                    }
                } footer: {
                    Text("extensions_no_repos")
                }
            }
            if !installed.isEmpty {
                Section("Installed") {
                    ForEach(installed) { item in
                        InstalledRow(item: item, progress: model.progress[item.pkgName]) {
                            trusting = item
                        } update: {
                            Task { await model.update(item) }
                        }
                        .swipeActions {
                            Button("Uninstall", role: .destructive) { removing = item }
                        }
                        .contextMenu {
                            Button("Uninstall", systemImage: "trash", role: .destructive) { removing = item }
                        }
                    }
                }
            }
            ForEach(Self.byLanguage(offers)) { group in
                Section(Self.languageName(group.lang)) {
                    ForEach(group.items) { offer in
                        AvailableRow(offer: offer, progress: model.progress[offer.pkgName]) {
                            Task { await model.install(offer) }
                        }
                    }
                }
            }
        }
        .searchable(text: $search)
        .refreshable { await model.refresh() }
        .overlay {
            if model.repos.isEmpty == false && installed.isEmpty && offers.isEmpty && !model.busy {
                ContentUnavailableView.search(text: query)
            }
        }
    }

    struct LanguageGroup: Identifiable {
        let lang: String
        let items: [AvailableExtension]
        var id: String { lang }
    }

    /// The offers by language, "all" (multi-language) first, then by name of the language.
    static func byLanguage(_ offers: [AvailableExtension]) -> [LanguageGroup] {
        let groups = Dictionary(grouping: offers, by: \.lang)
        return groups.keys.sorted { a, b in
            if a == "all" || b == "all" { return a == "all" && b != "all" }
            return languageName(a).localizedCaseInsensitiveCompare(languageName(b)) == .orderedAscending
        }.map { LanguageGroup(lang: $0, items: groups[$0] ?? []) }
    }

    static func languageName(_ code: String) -> String {
        switch code {
        case "all": return NSLocalizedString("Multiple languages", comment: "")
        case "other", "": return NSLocalizedString("Other", comment: "")
        default: return Locale.current.localizedString(forIdentifier: code) ?? code
        }
    }
}

/// An installed extension: name, version and language; Trust when it is not trusted, Update when there is one.
private struct InstalledRow: View {
    let item: InstalledExtension
    let progress: ExtensionProgress?
    let trust: () -> Void
    let update: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            ExtensionIcon(path: item.iconPath)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: item.name)
                Text(verbatim: "\(item.versionName) · \(ExtensionsView.languageName(item.lang))")
                    .font(.caption).foregroundStyle(.secondary)
                if item.isObsolete {
                    Text("Obsolete").font(.caption).foregroundStyle(.red)
                } else if !item.isTrusted {
                    Text("Not trusted").font(.caption).foregroundStyle(.orange)
                }
                if item.contentWarning == .nsfw {
                    Text("18+").font(.caption2.bold()).foregroundStyle(.red)
                }
            }
            Spacer(minLength: 8)
            if let progress {
                ProgressPhase(progress: progress)
            } else if !item.isTrusted {
                Button("Trust", action: trust).buttonStyle(.bordered)
            } else if item.hasUpdate {
                Button("Update", action: update).buttonStyle(.bordered)
            }
        }
    }
}

/// An extension a repo offers, with Install (or how its install goes).
private struct AvailableRow: View {
    let offer: AvailableExtension
    let progress: ExtensionProgress?
    let install: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: offer.name)
                Text(verbatim: offer.versionName).font(.caption).foregroundStyle(.secondary)
                if offer.contentWarning == .nsfw {
                    Text("18+").font(.caption2.bold()).foregroundStyle(.red)
                }
            }
            Spacer(minLength: 8)
            if let progress {
                ProgressPhase(progress: progress)
            } else {
                Button("Install", action: install).buttonStyle(.bordered)
            }
        }
    }
}

/// How an install goes: its phase, and how far a download is.
private struct ProgressPhase: View {
    let progress: ExtensionProgress

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            if let fraction = progress.fraction {
                ProgressView(value: fraction).frame(width: 60)
            } else {
                ProgressView()
            }
            Text(Self.name(progress.phase)).font(.caption2).foregroundStyle(.secondary)
        }
    }

    static func name(_ phase: InstallPhase) -> LocalizedStringKey {
        switch phase {
        case .queued, .unknown: return "Waiting"
        case .download: return "Downloading"
        case .verify: return "Verifying"
        case .convert: return "Converting"
        case .load: return "Loading"
        case .done: return "Installed"
        case .failed: return "Failed"
        }
    }
}

/// An installed extension's icon (a file of the host), or a placeholder.
private struct ExtensionIcon: View {
    let path: String?

    var body: some View {
        Group {
            if let path, let image = UIImage(contentsOfFile: path) {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                Image(systemName: "puzzlepiece.extension").foregroundStyle(.secondary)
            }
        }
        .frame(width: 36, height: 36)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// The model's message (an error, or an extension's toast), on the screen that is visible.
private struct MessageAlert: ViewModifier {
    @ObservedObject var model: ExtensionsModel
    let visible: Bool

    func body(content: Content) -> some View {
        content.alert(Text("Extensions"), isPresented: Binding(get: { visible && model.message != nil },
                                                               set: { if !$0 { model.message = nil } })) {
            Button("OK", role: .cancel) { model.message = nil }
        } message: {
            Text(verbatim: model.message ?? "")
        }
    }
}

/// Browse › Extensions › Repos: the repos the extensions come from. A repo is added by the URL of its index;
/// Bookmania comes with none.
struct ReposView: View {
    @ObservedObject private var model = ExtensionsModel.shared
    @State private var adding = false
    @State private var address = ""
    @State private var working = false
    @State private var visible = false

    var body: some View {
        List {
            Section {
                ForEach(model.repos) { repo in
                    Toggle(isOn: Binding(get: { repo.enabled }, set: { value in Task { await model.setEnabled(repo, value) } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: repo.name)
                            Text(verbatim: repo.indexUrl).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            if !repo.signingKeyFingerprint.isEmpty {
                                Text(verbatim: repo.signingKeyFingerprint).font(.caption2.monospaced()).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .swipeActions {
                        Button("Remove", role: .destructive) { Task { await model.removeRepo(repo) } }
                    }
                }
            } footer: {
                Text("extensions_repos_help")
            }
        }
        .overlay {
            if model.repos.isEmpty && !working {
                ContentUnavailableView {
                    Label("No repos", systemImage: "shippingbox")
                } description: {
                    Text("extensions_no_repos")
                }
            }
        }
        .navigationTitle("Repos")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if working {
                    ProgressView()
                } else {
                    Button("Add", systemImage: "plus") { adding = true }
                }
            }
        }
        .alert(Text("Add a repo"), isPresented: $adding) {
            TextField("https://…/index.min.json", text: $address)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("Add") {
                let url = address
                address = ""
                working = true
                Task {
                    await model.addRepo(url)
                    working = false
                }
            }
            Button("Cancel", role: .cancel) { address = "" }
        } message: {
            Text("extensions_add_repo_help")
        }
        .refreshable { await model.refresh() }
        .task { await model.load() }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .modifier(MessageAlert(model: model, visible: visible))
    }
}

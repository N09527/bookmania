import BookmaniaCore
import SwiftUI

/// A source's settings (E-3), as Android's source settings screen: each change goes to the source, which can refuse
/// it, and the list is shown again as the source returns it (a change can show, hide or change other settings).
@MainActor
final class SourcePreferencesModel: ObservableObject {
    let source: ExtensionSource
    @Published private(set) var preferences: [SourcePreference]?
    @Published var error: String?
    /// Whether a change was taken (the source's listing is then loaded again).
    private var changed = false

    init(source: ExtensionSource) {
        self.source = source
    }

    /// Whether a change was taken since the last call.
    func takeChanged() -> Bool {
        defer { changed = false }
        return changed
    }

    func load() async {
        do {
            try await ExtensionRuntime.shared.start()
            preferences = try await ExtensionRuntime.shared.client.preferences(source.id)
        } catch {
            self.error = ExtensionsModel.describe(error)
        }
    }

    func set(_ index: Int, _ value: JSONValue) async {
        guard let preference = preferences?[index] else { return }
        do {
            let result = try await ExtensionRuntime.shared.client.setPreference(source.id, index: index, key: preference.key,
                                                                                 value: value)
            preferences = result.preferences
            if result.accepted {
                changed = true
            } else {
                error = NSLocalizedString("source_setting_refused", comment: "")
            }
        } catch {
            self.error = ExtensionsModel.describe(error)
        }
    }
}

struct SourcePreferencesView: View {
    @ObservedObject var model: SourcePreferencesModel

    var body: some View {
        Group {
            if let preferences = model.preferences {
                Form {
                    ForEach(Array(preferences.enumerated()), id: \.offset) { index, preference in
                        if preference.visible {
                            SourcePreferenceRow(model: model, index: index, preference: preference)
                        }
                    }
                }
                .overlay {
                    if !preferences.contains(where: \.visible) {
                        ContentUnavailableView("No settings", systemImage: "gearshape")
                    }
                }
            } else if let error = model.error {
                ContentUnavailableView {
                    Label("Could not load", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(verbatim: error)
                } actions: {
                    Button("Try again") {
                        model.error = nil
                        Task { await model.load() }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(Text(verbatim: model.source.name))
        .navigationBarTitleDisplayMode(.inline)
        .alert(Text(verbatim: model.error ?? ""), isPresented: Binding(get: { model.preferences != nil && model.error != nil },
                                                                     set: { if !$0 { model.error = nil } })) {
            Button("OK", role: .cancel) { model.error = nil }
        }
        .task {
            if model.preferences == nil { await model.load() }
        }
    }
}

/// One setting: a switch, a list to choose from, several to choose, or a text to edit.
private struct SourcePreferenceRow: View {
    @ObservedObject var model: SourcePreferencesModel
    let index: Int
    let preference: SourcePreference
    @State private var editing = false
    @State private var text = ""

    private func change(_ value: JSONValue) {
        Task { await model.set(index, value) }
    }

    var body: some View {
        switch preference.type {
        case "switch", "checkBox":
            Toggle(isOn: Binding(get: { preference.boolValue }, set: { change(.bool($0)) })) { label }
                .disabled(!preference.isEditable)
        case "list":
            let values = preference.entryValues ?? []
            Picker(selection: Binding(get: { preference.stringValue ?? "" }, set: { change(.string($0)) })) {
                ForEach(0..<min(values.count, preference.entries?.count ?? 0), id: \.self) { i in
                    Text(verbatim: preference.entries?[i] ?? values[i]).tag(values[i])
                }
            } label: {
                label
            }
            .pickerStyle(.navigationLink)
            .disabled(!preference.isEditable)
        case "multiSelectList":
            NavigationLink {
                SourceMultiSelectView(model: model, index: index)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    label
                    Text(verbatim: preference.stringsValue.map(preference.entry(for:)).joined(separator: ", "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .disabled(!preference.isEditable)
        case "editText":
            Button {
                text = preference.stringValue ?? ""
                editing = true
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    label
                    if let value = preference.stringValue, !value.isEmpty {
                        Text(verbatim: value).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!preference.isEditable)
            .alert(Text(verbatim: preference.dialogTitle ?? preference.title ?? ""), isPresented: $editing) {
                TextField(text: $text) { Text(verbatim: preference.title ?? "") }
                Button("Cancel", role: .cancel) {}
                Button("OK") { change(.string(text)) }
            } message: {
                if let message = preference.dialogMessage { Text(verbatim: message) }
            }
        default:
            label.foregroundStyle(.secondary)
        }
    }

    private var label: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: preference.title ?? preference.key ?? "")
            if let summary = preference.shownSummary, !summary.isEmpty {
                Text(verbatim: summary).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// The values of a multiSelectList, each chosen or not; a change goes to the source at once.
private struct SourceMultiSelectView: View {
    @ObservedObject var model: SourcePreferencesModel
    let index: Int

    var body: some View {
        let preference = model.preferences.flatMap { index < $0.count ? $0[index] : nil }
        let values = preference?.entryValues ?? []
        let chosen = Set(preference?.stringsValue ?? [])
        List {
            ForEach(0..<min(values.count, preference?.entries?.count ?? 0), id: \.self) { i in
                Button {
                    var next = chosen
                    if next.contains(values[i]) { next.remove(values[i]) } else { next.insert(values[i]) }
                    // In the source's order.
                    let ordered = values.filter { next.contains($0) }
                    Task { await model.set(index, .array(ordered.map { .string($0) })) }
                } label: {
                    HStack {
                        Text(verbatim: preference?.entries?[i] ?? values[i]).foregroundStyle(.primary)
                        Spacer()
                        if chosen.contains(values[i]) {
                            Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                        }
                    }
                }
                .disabled(!(preference?.isEditable ?? false))
            }
        }
        .navigationTitle(Text(verbatim: preference?.dialogTitle ?? preference?.title ?? ""))
        .navigationBarTitleDisplayMode(.inline)
    }
}

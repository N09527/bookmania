import Foundation

/// A setting of a source (`PreferenceDto`: the androidx.preference kinds extensions use, as Android's source settings
/// screen shows them). `type` is "editText", "list", "multiSelectList", "switch" or "checkBox"; a kind this version
/// does not know is listed and cannot be changed.
public struct SourcePreference: Codable, Sendable, Hashable {
    public var type: String
    public var key: String?
    public var title: String?
    public var summary: String?
    public var visible: Bool
    public var enabled: Bool
    public var dialogTitle: String?
    public var dialogMessage: String?
    /// The labels of a list's values, and the values (entryValues) in the same order.
    public var entries: [String]?
    public var entryValues: [String]?
    /// The value now, and the source's default: a string (editText, list), strings (multiSelectList) or a Boolean
    /// (switch, checkBox).
    public var value: JSONValue?
    public var `default`: JSONValue?

    public init(type: String, key: String? = nil, title: String? = nil, summary: String? = nil, visible: Bool = true,
                enabled: Bool = true, dialogTitle: String? = nil, dialogMessage: String? = nil, entries: [String]? = nil,
                entryValues: [String]? = nil, value: JSONValue? = nil, default: JSONValue? = nil) {
        self.type = type
        self.key = key
        self.title = title
        self.summary = summary
        self.visible = visible
        self.enabled = enabled
        self.dialogTitle = dialogTitle
        self.dialogMessage = dialogMessage
        self.entries = entries
        self.entryValues = entryValues
        self.value = value
        self.default = `default`
    }

    private enum Keys: String, CodingKey {
        case type, key, title, summary, visible, enabled, dialogTitle, dialogMessage, entries, entryValues, value, `default`
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? ""
        key = try c.decodeIfPresent(String.self, forKey: .key)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        visible = try c.decodeIfPresent(Bool.self, forKey: .visible) ?? true
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        dialogTitle = try c.decodeIfPresent(String.self, forKey: .dialogTitle)
        dialogMessage = try c.decodeIfPresent(String.self, forKey: .dialogMessage)
        entries = try c.decodeIfPresent([String].self, forKey: .entries)
        entryValues = try c.decodeIfPresent([String].self, forKey: .entryValues)
        value = try c.decodeIfPresent(JSONValue.self, forKey: .value)
        self.default = try c.decodeIfPresent(JSONValue.self, forKey: .default)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(type, forKey: .type)
        try c.encodeIfPresent(key, forKey: .key)
        try c.encodeIfPresent(title, forKey: .title)
        try c.encodeIfPresent(summary, forKey: .summary)
        try c.encode(visible, forKey: .visible)
        try c.encode(enabled, forKey: .enabled)
        try c.encodeIfPresent(dialogTitle, forKey: .dialogTitle)
        try c.encodeIfPresent(dialogMessage, forKey: .dialogMessage)
        try c.encodeIfPresent(entries, forKey: .entries)
        try c.encodeIfPresent(entryValues, forKey: .entryValues)
        try c.encodeIfPresent(value, forKey: .value)
        try c.encodeIfPresent(self.default, forKey: .default)
    }

    /// The text of an editText, the value of a list (nil when none is chosen).
    public var stringValue: String? {
        if case let .string(text) = value { return text }
        if case let .string(text) = self.default { return text }
        return nil
    }

    /// The values chosen in a multiSelectList.
    public var stringsValue: [String] {
        for candidate in [value, self.default] {
            if case let .array(items) = candidate {
                return items.compactMap { if case let .string(text) = $0 { return text } else { return nil } }
            }
        }
        return []
    }

    /// Whether a switch or a checkBox is on.
    public var boolValue: Bool {
        if case let .bool(on) = value { return on }
        if case let .bool(on) = self.default { return on }
        return false
    }

    /// The label of a list's value (its entry), or the value when it has none.
    public func entry(for value: String) -> String {
        guard let values = entryValues, let index = values.firstIndex(of: value), let entries, index < entries.count else {
            return value
        }
        return entries[index]
    }

    /// The summary as Android shows it: a list's "%s" is its chosen entry.
    public var shownSummary: String? {
        guard let summary else { return nil }
        guard type == "list", summary.contains("%s") else { return summary }
        return summary.replacingOccurrences(of: "%s", with: stringValue.map(entry(for:)) ?? "")
    }

    /// Whether the app can change it (a kind it knows, and enabled).
    public var isEditable: Bool {
        enabled && ["editText", "list", "multiSelectList", "switch", "checkBox"].contains(type)
    }
}

/// The answer to a change: whether the source took it (its listener can refuse), and its settings after it.
public struct SourcePreferenceResult: Codable, Sendable, Equatable {
    public var accepted: Bool
    public var preferences: [SourcePreference]

    public init(accepted: Bool, preferences: [SourcePreference]) {
        self.accepted = accepted
        self.preferences = preferences
    }
}

extension ExtensionHostClient {
    /// The source's settings, in their order (none when it has no settings).
    public func preferences(_ sourceId: String) async throws -> [SourcePreference] {
        try await call("source.preferences", SourceParams(sourceId: sourceId))
    }

    /// Changes the setting at `index` (with its key, so that a list that changed meanwhile is not changed in the
    /// wrong place) to `value`: a string, strings or a Boolean, as its kind has it.
    public func setPreference(_ sourceId: String, index: Int, key: String?, value: JSONValue) async throws -> SourcePreferenceResult {
        try await call("source.setPreference", SetPreferenceParams(sourceId: sourceId, index: index, key: key, value: value))
    }

    struct SetPreferenceParams: Codable {
        var sourceId: String
        var index: Int
        var key: String?
        var value: JSONValue
    }
}

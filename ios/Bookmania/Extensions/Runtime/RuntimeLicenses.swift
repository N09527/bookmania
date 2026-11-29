import Foundation

/// The licences of the extension runtime (docs/extensions-and-sync/design.md, E-1), shown in More › Open source
/// licenses. They are in the app bundle's ExtensionRuntime folder, which only builds with the embedded VM have:
/// - licenses/<folder>/component.toml and that folder's licence files: what is linked into the app or run by its VM
///   (OpenJ9, OMR, the OpenJDK class library, libffi and zlib from the runtime's package; the Oneechan runtime,
///   Suwayomi-Server and the Android API from ios/Licenses/ExtensionRuntime);
/// - jre/legal/<module>/: the notices of the Java runtime image's modules;
/// - licenses/host/index.tsv and licenses/host/<group>/<name>/: the extension host's libraries
///   (written by ios/Tools/extension-licenses.py), with host/Apache-2.0.txt and host/EPL-2.0.txt.
struct RuntimeLicenses: Sendable {
    struct Component: Identifiable, Sendable {
        let id: String
        let name: String
        let version: String
        let license: String
        let declared: String
        let url: String
        let linking: String
        let files: [URL]
    }

    struct Library: Identifiable, Sendable {
        var id: String { "\(group):\(name):\(version)" }
        let group: String
        let name: String
        let version: String
        let declared: String
        let usedUnder: String
        /// Where its source code is, for libraries used under a licence that requires it to be available (MPL, EPL).
        let sourceCode: String?
        let files: [URL]
    }

    struct Module: Identifiable, Sendable {
        let id: String
        let files: [URL]
    }

    let components: [Component]
    let modules: [Module]
    let libraries: [Library]
    /// Full licence texts that libraries are used under, by file name (Apache-2.0.txt, EPL-2.0.txt).
    let texts: [String: URL]

    /// The runtime's licences in this app's bundle, or nil when the build has no extension runtime (read once).
    static let bundled: RuntimeLicenses? = load(Bundle.main.bundleURL.appendingPathComponent("ExtensionRuntime",
                                                                                              isDirectory: true))

    static func load(_ root: URL) -> RuntimeLicenses? {
        let licenses = root.appendingPathComponent("licenses", isDirectory: true)
        guard FileManager.default.fileExists(atPath: licenses.path) else { return nil }
        var components: [Component] = []
        for folder in directories(in: licenses) where folder.lastPathComponent != "host" {
            let manifest = folder.appendingPathComponent("component.toml")
            guard let text = read(manifest) else { continue }
            let fields = parseFields(text)
            components.append(Component(
                id: folder.lastPathComponent,
                name: fields["name"] ?? folder.lastPathComponent,
                version: fields["version"] ?? "",
                license: fields["license"] ?? "",
                declared: fields["declared"] ?? "",
                url: fields["url"] ?? "",
                linking: fields["linking"] ?? "",
                files: files(in: folder).filter { $0.lastPathComponent != "component.toml" }
            ))
        }
        components.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

        let legal = root.appendingPathComponent("jre/legal", isDirectory: true)
        let modules = directories(in: legal).map { Module(id: $0.lastPathComponent, files: files(in: $0)) }

        let host = licenses.appendingPathComponent("host", isDirectory: true)
        var libraries: [Library] = []
        if let index = read(host.appendingPathComponent("index.tsv")) {
            libraries = parseIndex(index).map { row in
                let folder = host.appendingPathComponent(row.group, isDirectory: true)
                    .appendingPathComponent(row.name, isDirectory: true)
                return Library(group: row.group, name: row.name, version: row.version, declared: row.declared,
                               usedUnder: row.usedUnder, sourceCode: row.sourceCode, files: files(in: folder))
            }
        }
        var texts: [String: URL] = [:]
        for name in ["Apache-2.0.txt", "EPL-2.0.txt"] {
            let url = host.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) { texts[name] = url }
        }
        return RuntimeLicenses(components: components, modules: modules, libraries: libraries, texts: texts)
    }

    /// The texts to show for a library: its own licence files, then the full text of the licence it is used under when
    /// none of them has it (most Apache-licensed jars carry no licence file).
    func texts(of library: Library) -> [(title: String, text: String)] {
        var out = library.files.compactMap { url in Self.read(url).map { (title: url.lastPathComponent, text: $0) } }
        let full: [(pattern: String, marker: String, file: String)] = [
            ("Apache", "TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION", "Apache-2.0.txt"),
            ("EPL|Eclipse Public", "Eclipse Public License - v 2.0", "EPL-2.0.txt"),
        ]
        for entry in full where library.usedUnder.range(of: entry.pattern, options: .regularExpression) != nil {
            if !out.contains(where: { $0.text.contains(entry.marker) }),
               let url = texts[entry.file], let text = Self.read(url) {
                out.append((title: entry.file, text: text))
            }
        }
        return out
    }

    static func texts(of files: [URL]) -> [(title: String, text: String)] {
        files.compactMap { url in read(url).map { (title: url.lastPathComponent, text: $0) } }
    }

    // MARK: - Files

    struct IndexRow: Equatable {
        let group: String
        let name: String
        let version: String
        let declared: String
        let usedUnder: String
        let sourceCode: String?
    }

    /// The rows of host/index.tsv (group, name, version, declared licence, used under, source code, files from, files),
    /// by its header's column names.
    static func parseIndex(_ text: String) -> [IndexRow] {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        guard let header = lines.first?.components(separatedBy: "\t") else { return [] }
        func column(_ name: String) -> Int? { header.firstIndex(of: name) }
        guard let group = column("group"), let name = column("name"), let version = column("version") else { return [] }
        let declared = column("declared licence"), used = column("used under"), source = column("source code")
        return lines.dropFirst().compactMap { line in
            let cells = line.components(separatedBy: "\t")
            func cell(_ index: Int?) -> String? {
                guard let index, index < cells.count, cells[index] != "-", !cells[index].isEmpty else { return nil }
                return cells[index]
            }
            guard let g = cell(group), let n = cell(name), let v = cell(version) else { return nil }
            let declaredAs = cell(declared) ?? ""
            return IndexRow(group: g, name: n, version: v, declared: declaredAs, usedUnder: cell(used) ?? declaredAs,
                            sourceCode: cell(source))
        }
    }

    /// The `key = "value"` lines of a component.toml (the format of the runtime's package.sh).
    static func parseFields(_ text: String) -> [String: String] {
        var fields: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let equals = line.range(of: "=") else { continue }
            let key = line[..<equals.lowerBound].trimmingCharacters(in: .whitespaces)
            var value = line[equals.upperBound...].trimmingCharacters(in: .whitespaces)
            if value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") {
                value = unescape(String(value.dropFirst().dropLast()))
            }
            if !key.isEmpty { fields[key] = value }
        }
        return fields
    }

    private static func unescape(_ text: String) -> String {
        var out = ""
        var escaped = false
        for character in text {
            if escaped {
                out.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else {
                out.append(character)
            }
        }
        return out
    }

    static func read(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    private static func directories(in folder: URL) -> [URL] {
        entries(in: folder).filter { isDirectory($0) }
    }

    private static func files(in folder: URL) -> [URL] {
        entries(in: folder).filter { !isDirectory($0) }
    }

    private static func entries(in folder: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                                 options: [.skipsHiddenFiles])) ?? []
        return urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }
}

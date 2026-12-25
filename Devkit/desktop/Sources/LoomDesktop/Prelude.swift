import Foundation
import LoomCompiler
import LoomCore

struct Prelude {
    final class Source {
        static let none = Source("")
        let text: String
        private(set) lazy var prepared = Result { try LoomCompiler.PreparedPrelude(text) }

        init(_ text: String) { self.text = text }
    }

    let source: Source
    var text: String { source.text }
    let libraries: LoomLibraries
    let nativeControls: Set<NodeKind>

    private var inputs: [String] = []
    private var declarations: Data?
    private var contracts: Data?
    private static let lock = NSLock()
    private static var known: [URL: Prelude] = [:]

    static func files(_ file: URL) -> [URL] {
        let folder = file.deletingLastPathComponent()
        let folders = ["modules", "families"].map(folder.appendingPathComponent)
        return [file] + ["TelegramLibraries.json", "contracts.json"].map(folder.appendingPathComponent) + folders + folders.flatMap(sources)
    }

    private static func sources(_ folder: URL) -> [URL] {
        let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        return (files ?? []).filter { $0.pathExtension == "loom" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func cached(_ file: URL?, refresh: Bool = false) throws -> Prelude {
        guard let file else { return try Prelude(nil) }
        let previous = lock.withLock { known[file] }
        if !refresh, let previous { return previous }
        let made = try Prelude(file, previous: previous)
        lock.withLock { known[file] = made }
        return made
    }

    init(_ file: URL?, previous: Prelude? = nil) throws {
        guard let file else {
            source = .none
            libraries = .standard
            nativeControls = []
            return
        }
        let folder = file.deletingLastPathComponent()
        let core = try String(contentsOf: file, encoding: .utf8)
        for module in Self.sources(folder.appendingPathComponent("modules")) {
            LoomHostModules.register("telegram:" + module.deletingPathExtension().lastPathComponent, text: try String(contentsOf: module, encoding: .utf8))
        }
        let families = try Self.sources(folder.appendingPathComponent("families")).map {
            LoomPreludeBundle.Family(name: $0.deletingPathExtension().lastPathComponent, text: try String(contentsOf: $0, encoding: .utf8))
        }
        func read(_ name: String) throws -> Data? {
            let url = folder.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: url.path) ? try Data(contentsOf: url) : nil
        }
        declarations = try read("TelegramLibraries.json")
        contracts = try read("contracts.json")
        let keys = [LoomScreenBuild.digest(core)] + families.flatMap { [$0.name, LoomScreenBuild.digest($0.text)] }
        if let previous, keys == previous.inputs, declarations == previous.declarations, contracts == previous.contracts {
            self = previous
            return
        }
        inputs = keys
        let whole = families.isEmpty || LoomPreludeBundle(core) != nil ? core
            : LoomPreludeBundle(core: core + "\n" + (try Self.forwarding(contracts)), families: families).text
        source = Source(Self.expand(whole))
        libraries = try Self.registry(declarations)
        nativeControls = declarations != nil ? [.textField] : []
    }

    private static func decode<T: Decodable>(_ data: Data, _ make: (Value) throws -> T) throws -> T {
        let value = LoomJSON.decodeUTF8(data, maxBytes: data.count, maxNodes: 2_000_000, maxDepth: 48, strict: true)
        if let made = value.flatMap({ try? make($0) }) { return made }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private struct Contracts: Decodable {
        struct Link: Decodable {
            let base, variant, component: String?
            let map: [String: String]?
            let content: Bool?
            let parameters: [String]?

            init(_ value: Value) throws {
                let fields = try Fields(value)
                base = try fields.text("base")
                variant = try fields.text("variant")
                component = try fields.text("component")
                map = try fields["map"].map { try Fields($0).record.reduce(into: [:]) { $0[$1.key] = try Fields.text($1.value) } }
                content = try fields["content"].map { if case let .bool(flag) = $0 { flag } else { throw Fields.Mismatch() } }
                parameters = try fields.texts("parameters")
            }
        }

        let contracts: [String: Link]

        init(_ value: Value) throws {
            contracts = try Fields(Fields(value)["contracts"]).record.reduce(into: [:]) { $0[$1.key] = try Link($1.value) }
        }
    }

    private static func forwarding(_ file: Data?) throws -> String {
        guard let file else { return "" }
        let links = try decode(file, Contracts.init).contracts
        func component(_ name: String) -> String { links[name]?.component ?? name }
        return links.sorted { $0.key < $1.key }.compactMap { name, link -> String? in
            guard let base = link.base, let parameters = link.parameters else { return nil }
            var arguments = parameters.map { parameter -> String in
                let key = String(parameter.prefix { !" =:".contains($0) })
                return "\(link.map?[key] ?? key): \(key)"
            }
            if let variant = link.variant { arguments.append("variant: .\(variant)") }
            let call = "\(component(base))(\(arguments.joined(separator: ", ")))" + (link.content == true ? " { content }" : "")
            return "component \(component(name))(\(parameters.joined(separator: ", "))) { \(call) }\n"
        }.joined()
    }

    private static func expand(_ text: String) -> String {
        let bytes = Array(text.utf8), brace = UInt8(ascii: "{")
        let marks = bytes.indices.dropLast().filter { bytes[$0] == brace && bytes[$0 + 1] == brace }
        guard !marks.isEmpty else { return text }
        let alphas = [0.6] + (0...32).map { i -> Double in
            let t = Double(i) / 32
            return 0.6 * (1 - t * t * t * (t * (t * 6 - 15) + 10))
        }
        let colors = "[" + alphas.map { "color(.background, opacity: \($0))" }.joined(separator: ", ") + "]"
        let stops = "[0.0, " + (0...32).map { String(0.4 + 0.6 * Double($0) / 32) }.joined(separator: ", ") + "]"
        let values = [("{{barFadeColors}}", colors), ("{{barFadeStops}}", stops)]
        var expanded = "", copied = 0
        for mark in marks {
            guard let (name, value) = values.first(where: { bytes[mark...].starts(with: $0.0.utf8) }) else { continue }
            expanded += String(decoding: bytes[copied..<mark], as: UTF8.self) + value
            copied = mark + name.utf8.count
        }
        return expanded + String(decoding: bytes[copied...], as: UTF8.self)
    }

    private struct Declaration: Decodable {
        struct Function: Decodable {
            let name, summary, kind, access: String
            let parameters, parameterTypes: [String]?
            let optional: Int?
            let returnType, sensitive: String?

            init(_ value: Value) throws {
                let fields = try Fields(value)
                name = try Fields.text(fields["name"])
                summary = try Fields.text(fields["summary"])
                kind = try Fields.text(fields["kind"])
                access = try Fields.text(fields["access"])
                parameters = try fields.texts("parameters")
                parameterTypes = try fields.texts("parameterTypes")
                optional = try fields["optional"].map { if case let .int(count) = $0 { count } else { throw Fields.Mismatch() } }
                returnType = try fields.text("returnType")
                sensitive = try fields.text("sensitive")
            }
        }

        let name, summary: String
        let scope, sensitive: String?
        let functions: [Function]

        init(_ value: Value) throws {
            let fields = try Fields(value)
            name = try Fields.text(fields["name"])
            summary = try Fields.text(fields["summary"])
            scope = try fields.text("scope")
            sensitive = try fields.text("sensitive")
            functions = try Fields.list(fields["functions"]).map(Function.init)
        }
    }

    private static func sensitivity(_ name: String?) throws -> LoomSensitivity? {
        guard let name else { return nil }
        guard let known = LoomSensitivity.allCases.first(where: { "\($0)" == name }) else { throw Failure("unknown sensitivity \(name)") }
        return known
    }

    private static func registry(_ file: Data?) throws -> LoomLibraries {
        guard let file else { return .standard }
        let kinds: [String: LoomFunction.Kind] = ["action": .action, "async": .async, "pure": .pure, "source": .source]
        let declared = LoomLibraries()
        for library in LoomLibraries.standard.libraries.values { declared.declare(library) }
        for entry in try decode(file, { try Fields.list($0).map(Declaration.init) }) where entry.scope != "host" {
            let prefix = entry.name + "."
            declared.declare(LoomLibrary(name: entry.name, summary: entry.summary, sensitive: try sensitivity(entry.sensitive), functions: try entry.functions.map { f in
                guard let kind = kinds[f.kind], let access = LoomAccess.allCases.first(where: { $0.name == f.access }) else { throw Failure("bad declaration \(f.name)") }
                return LoomFunction(f.name.hasPrefix(prefix) ? f.name : prefix + f.name, f.parameters ?? [], parameterTypes: f.parameterTypes ?? [],
                                    optional: f.optional ?? 0, kind: kind, access: access, returnType: f.returnType, sensitive: try sensitivity(f.sensitive), summary: f.summary)
            }))
        }
        let registry = LoomLibraries.standard.merged(with: declared)
        if registry.function("ui.pass", kind: .action) != nil {
            registry.implementAction("ui.pass") { _, call in (call.renderer as? Screen)?.passEvent() }
        }
        Screen.implementMenu(in: registry)
        Screen.implementConfirm(in: registry)
        if registry.function("ui.focus", kind: .action) != nil {
            registry.implementAction("ui.focus") { arguments, call in
                guard let id = arguments.first?.asString else { return }
                (call.renderer as? Screen)?.wantFocus(id, selectAll: arguments.count > 1 && arguments[1].isTruthy)
            }
        }
        if registry.function("ui.shake", kind: .action) != nil {
            registry.implementAction("ui.shake") { arguments, call in
                guard let id = arguments.first?.asString else { return }
                (call.renderer as? Screen)?.wantShake(id, silent: arguments.count > 1 && arguments[1].isTruthy)
            }
        }
        if registry.function("ui.unfocus", kind: .action) != nil {
            registry.implementAction("ui.unfocus") { _, call in (call.renderer as? Screen)?.endEditing() }
        }
        return registry
    }
}

private struct Fields {
    struct Mismatch: Error {}

    let record: LoomRecord

    init(_ value: Value?) throws {
        guard case let .record(record)? = value else { throw Mismatch() }
        self.record = record
    }

    subscript(key: String) -> Value? { record[key].flatMap { $0.isNull ? nil : $0 } }

    func text(_ key: String) throws -> String? { try self[key].map(Self.text) }

    func texts(_ key: String) throws -> [String]? { try self[key].map { try Self.list($0).map(Self.text) } }

    static func text(_ value: Value?) throws -> String {
        guard case let .string(text)? = value else { throw Mismatch() }
        return text
    }

    static func list(_ value: Value?) throws -> [Value] {
        guard case let .list(items)? = value else { throw Mismatch() }
        return items
    }
}

struct FileStamp: Equatable {
    let size, file: UInt64?
    let modified: Date?

    init(_ path: String) {
        let found = try? FileManager.default.attributesOfItem(atPath: path)
        size = (found?[.size] as? NSNumber)?.uint64Value
        file = (found?[.systemFileNumber] as? NSNumber)?.uint64Value
        modified = found?[.modificationDate] as? Date
    }
}

enum StringsFiles {
    static let limit = 4
    private(set) static var readings = 0
    private static let lock = NSLock()
    private static var known: [(file: URL, stamp: FileStamp, strings: [String: String])] = []

    static func strings(_ file: URL) throws -> [String: String] {
        let stamp = FileStamp(file.resolvingSymlinksInPath().path)
        if let kept = lock.withLock({ known.first { $0.file == file && $0.stamp == stamp } }) { return kept.strings }
        let strings = try Environment.parse(text(Data(contentsOf: file), of: file))
        lock.withLock {
            readings += 1
            known = known.filter { $0.file != file }.suffix(limit - 1) + [(file, stamp, strings)]
        }
        return strings
    }

    private static func text(_ data: Data, of file: URL) throws -> String {
        let encoding: String.Encoding = data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) ? .utf16 : .utf8
        guard let text = String(data: data, encoding: encoding) else { throw Failure("\(file.lastPathComponent) is neither UTF-8 nor UTF-16 text") }
        return text
    }
}

final class Environment: LoomEnvironment {
    var strings: [String: String] = [:]
    var fallback: LoomEnvironment?
    weak var type: Typesetter?
    var sizes: (String) -> CGSize? = { _ in nil }
    var symbols: (String) -> Bool = { _ in false }

    init(_ file: URL?) throws {
        _ = TextQueries.install
        if let file { strings = try StringsFiles.strings(file) }
    }

    static func parse(_ text: String) throws -> [String: String] {
        let quote = UInt8(ascii: "\""), backslash = UInt8(ascii: "\\"), separator = "\" = \"".utf8, bytes = Array(text.utf8)
        var result: [String: String] = [:]
        for var line in bytes.split(separator: UInt8(ascii: "\n")) {
            if line.last == UInt8(ascii: "\r"), line.endIndex < bytes.endIndex { line.removeLast() }
            let body = line.first == quote && line.last == UInt8(ascii: ";") ? line
                : ArraySlice(String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespaces).utf8)
            guard body.first == quote else { continue }
            let record = body.dropFirst().dropLast(2)
            guard body.suffix(2).elementsEqual("\";".utf8), let end = record.indices.first(where: { record[$0...].starts(with: separator) }) else {
                throw Failure("bad string line: \(String(decoding: line, as: UTF8.self))")
            }
            func clean(_ bytes: ArraySlice<UInt8>) -> String {
                guard bytes.contains(backslash) else { return String(decoding: bytes, as: UTF8.self) }
                var rest = bytes.makeIterator()
                var decoded: [UInt8] = []
                while let byte = rest.next() {
                    guard byte == backslash, let following = rest.next() else {
                        decoded.append(byte)
                        continue
                    }
                    switch following {
                    case UInt8(ascii: "n"): decoded.append(UInt8(ascii: "\n"))
                    case backslash, quote: decoded.append(following)
                    default: decoded += [byte, following]
                    }
                }
                return String(decoding: decoded, as: UTF8.self)
            }
            result[clean(record[..<end])] = clean(record[(end + separator.count)...])
        }
        return result
    }

    func localized(_ key: String) -> String {
        if let known = strings[key] { return known }
        if let fallback { return fallback.localized(key) }
        if key.contains(".") { Log.missing("string", key) }
        return key
    }

    var loomLocale: Locale { fallback?.loomLocale ?? LoomEnvironmentDefaults.locale }
    var loomTimeZone: TimeZone { fallback?.loomTimeZone ?? LoomEnvironmentDefaults.timeZone }

    func formatted(_ key: String, _ args: [Value]) -> String? {
        if let fallback { return fallback.formatted(key, args) }
        let count = args.first?.asInt
        let template: String?
        if let count, key.hasSuffix("_other") {
            let base = String(key.dropLast("_other".count))
            template = strings[base + (count.magnitude == 1 ? "_one" : "_other")] ?? strings[key] ?? strings[base + "_countable"]
        } else {
            template = count.flatMap({ strings[key + ($0 == 1 ? "_one" : "_other")] ?? strings[key + "_countable"] }) ?? strings[key]
        }
        return template.flatMap { VM.fill($0, args.map(\.text)) }
    }

    func imageSize(_ name: String) -> CGSize? { sizes(name) }

    func drawsSymbol(_ name: String) -> Bool? { symbols(name) }
}

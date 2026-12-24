import Foundation
import LoomCompiler
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI

public enum LoomPortableDiff {
    public static func readTree(_ url: URL) throws -> [[String: Any]] {
        let data = try Data(contentsOf: url)
        guard let value = LoomJSON.decodeUTF8(data, maxBytes: 4 << 20, maxNodes: 200000, maxDepth: 32)?.json,
              let rows = value as? [[String: Any]] ?? (value as? [String: Any])?["elements"] as? [[String: Any]] else {
            throw LoomToolError("Expected an element tree")
        }
        return rows
    }

    public static func compare(before: URL, after: URL, points: Double = 0, color: Int = 0) throws -> [[String: Any]] {
        guard points.isFinite, points >= 0 else {
            throw LoomToolError("--points takes a finite nonnegative number")
        }
        guard color >= 0 else {
            throw LoomToolError("--color takes a nonnegative integer")
        }
        return LoomElementDiff.compare(try readTree(before), try readTree(after), points: points, color: color)
    }
}

public enum LoomPortableFind {
    struct QuotedPrefixes {
        private static let quote = UInt8(ascii: "\"")
        private static let lookalikes: Set<Unicode.Scalar> = ["\u{212A}", "\u{37E}", "\u{1FEF}"]
        private let texts: [String]
        private let tails: [[UInt8]]
        private let indices: [[Int]]

        init(_ texts: [String]) {
            self.texts = texts
            tails = texts.map { Array($0.utf8) }
            var indices = [[Int]](repeating: [], count: 256)
            for (index, tail) in tails.enumerated() {
                if let first = tail.first { indices[Int(first)].append(index) }
            }
            self.indices = indices
        }

        func found(in source: String) -> [Bool] {
            let bytes = Array(source.utf8)
            var hits = [Bool](repeating: false, count: tails.count)
            var high: UInt8 = 0
            for (offset, byte) in bytes.enumerated() {
                high |= byte
                guard byte == Self.quote, offset + 1 < bytes.count else { continue }
                let start = offset + 1
                for index in indices[Int(bytes[start])] where !hits[index] {
                    let tail = tails[index], end = start + tail.count
                    if end <= bytes.count, bytes[end - 1] == tail[tail.count - 1], bytes[start..<end].elementsEqual(tail) { hits[index] = true }
                }
            }
            if high < 128, tails.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0 < 128 } }) { return hits }
            let needsSearch = source.unicodeScalars.contains(where: Self.lookalikes.contains)
            return texts.indices.map { index in
                guard hits[index] || needsSearch || tails[index].isEmpty || tails[index].contains(where: { $0 >= 128 }) else { return false }
                return source.contains("\"" + texts[index])
            }
        }
    }

    public struct ScreenMatch: Equatable {
        public let id: String
        public let file: String
        public var hosts: [String] = []
        public var libraries: [String] = []
        public let imports: [String]

        public init(id: String, file: String, hosts: [String] = [], libraries: [String] = [], imports: [String]) {
            self.id = id
            self.file = file
            self.hosts = hosts
            self.libraries = libraries
            self.imports = imports
        }

        public var formattedLines: [String] {
            ["  \(file)"] + (hosts + libraries).map { "    \($0)" }
        }

        public var dictionary: [String: Any] {
            ["id": id, "file": file, "hosts": hosts, "libraries": libraries, "imports": imports]
        }
    }

    public struct Match: Equatable {
        public let key: String
        public let text: String
        public let screens: [ScreenMatch]

        public init(key: String, text: String, screens: [ScreenMatch]) {
            self.key = key
            self.text = text
            self.screens = screens
        }

        public var formattedText: String {
            (["\(key) — \(text)"] + screens.flatMap(\.formattedLines)).joined(separator: "\n")
        }

        public var dictionary: [String: Any] {
            ["key": key, "text": text, "screens": screens.map(\.dictionary)]
        }
    }

    public static func matchingStrings(_ query: String, in table: [String: String], limit: Int = 15) -> [(key: String, value: String)] {
        let compact = query.lowercased()
        let words = compact.split(whereSeparator: { $0 == " " || $0 == "." }).map(String.init)
        guard !words.isEmpty, limit > 0 else { return [] }
        var higherRankedCount = 0
        var hits = table.compactMap { entry -> (rank: Int, length: Int, key: String, value: String)? in
            let key = entry.key.lowercased()
            var value: String?
            for word in words where !key.contains(word) {
                if value == nil {
                    if higherRankedCount >= limit, !key.hasPrefix(compact) { return nil }
                    value = entry.value.lowercased()
                }
                guard value?.contains(word) == true else { return nil }
            }
            let rank = key.hasPrefix(compact) ? 0 : (value == nil ? 1 : 2)
            if rank < 2 { higherRankedCount += 1 }
            return (rank, entry.key.count, entry.key, entry.value)
        }
        hits.sort { ($0.rank, $0.length, $0.key) < ($1.rank, $1.length, $1.key) }
        return hits.prefix(limit).map { ($0.key, $0.value) }
    }

    private static func relativePath(_ url: URL, to root: URL) -> String {
        let standardizedRoot = root.standardizedFileURL.path
        let resolvedRoot = root.standardizedFileURL.resolvingSymlinksInPath().path
        let prefixes = [standardizedRoot, resolvedRoot].map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        let candidate = url.standardizedFileURL.path
        for prefix in prefixes where candidate.hasPrefix(prefix) {
            return String(candidate.dropFirst(prefix.count))
        }
        let resolvedCandidate = url.standardizedFileURL.resolvingSymlinksInPath().path
        for prefix in prefixes where resolvedCandidate.hasPrefix(prefix) {
            return String(resolvedCandidate.dropFirst(prefix.count))
        }
        return candidate
    }

    private static func callsPlural(_ base: String, in source: String) -> Bool {
        source.range(of: "\\bl10nPlural\\s*\\(\\s*\"" + NSRegularExpression.escapedPattern(for: base) + "\"", options: .regularExpression) != nil
    }

    public static func find(_ query: String, at root: URL, strings: [String: String], hostSources: [String]) throws -> [Match] {
        let found = matchingStrings(query, in: strings, limit: 15)
        if found.isEmpty { return [] }
        let keys = Array(Set(found.map(\.key)))
        let plurals = keys.compactMap { key in
            ["_other", "_one"].first(where: key.hasSuffix).map { (key: key, base: String(key.dropLast($0.count))) }
        }
        let quotedKeys = QuotedPrefixes((keys + plurals.map(\.base)).map { $0 + "\"" })
        var matchedScreens: [(keys: Set<String>, screen: ScreenMatch)] = []
        var screenIndicesByPackage: [URL: [Int]] = [:]
        let screens = LoomPortableCheck.repositoryScreens(root: root)
        for (id, file) in screens.sorted(by: { $0.key < $1.key }) {
            guard let source = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let hits = quotedKeys.found(in: source)
            var matching = Set(zip(keys, hits).filter(\.1).map(\.0))
            for (plural, isQuoted) in zip(plurals, hits.dropFirst(keys.count)) where isQuoted && callsPlural(plural.base, in: source) {
                matching.insert(plural.key)
            }
            if matching.isEmpty { continue }
            let index = try LoomSourceIndex.scan(source)
            let pkg = file.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            screenIndicesByPackage[pkg, default: []].append(matchedScreens.count)
            matchedScreens.append((keys: matching, screen: ScreenMatch(id: id, file: relativePath(file, to: root), imports: index.imports)))
        }
        func scan(_ files: [URL], for indices: [Int]) {
            let screens = indices.map { matchedScreens[$0].screen }
            let ids = QuotedPrefixes(screens.map { $0.id + "\"" })
            let modules = Array(Set(screens.flatMap(\.imports))), libraries = QuotedPrefixes(modules.map { $0 + "." })
            for file in files {
                guard let source = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let canImplement = !modules.isEmpty && (file.lastPathComponent.hasSuffix("LoomLibrary.swift") || source.contains(".implement"))
                let implemented = canImplement ? Set(zip(modules, libraries.found(in: source)).filter(\.1).map(\.0)) : []
                for (index, isHost) in zip(indices, ids.found(in: source)) {
                    let isLibrary = !implemented.isDisjoint(with: matchedScreens[index].screen.imports)
                    guard isHost || isLibrary else { continue }
                    let path = relativePath(file, to: root)
                    if isHost { matchedScreens[index].screen.hosts.append(path) }
                    if isLibrary { matchedScreens[index].screen.libraries.append(path) }
                }
            }
        }
        for (package, indices) in screenIndicesByPackage {
            scan(LoomPortableCheck.walk(package) { $0.pathExtension == "swift" }, for: indices)
        }
        if !matchedScreens.isEmpty {
            let appFiles = hostSources.flatMap { path in LoomPortableCheck.walk(root.appendingPathComponent(path)) { $0.pathExtension == "swift" } }
            scan(appFiles, for: Array(matchedScreens.indices))
        }
        var matches: [String: [ScreenMatch]] = [:]
        for (keys, screen) in matchedScreens {
            for key in keys { matches[key, default: []].append(screen) }
        }
        return found.map { Match(key: $0.key, text: $0.value, screens: matches[$0.key] ?? []) }
    }
}

public enum LoomPortableAST {
    public static let maxDiffLines = 80
    public static let maxEdits = 64

    public static func shortDiff(from old: String, to new: String, name: String) -> String {
        guard old != new else { return "" }
        guard let diff = LoomTextMerge.unifiedDiff(from: old, to: new, name: name + ".loom") else {
            return "the change is too large to diff"
        }
        let lines = diff.components(separatedBy: "\n")
        guard lines.count > maxDiffLines else { return diff }
        return lines.prefix(maxDiffLines).joined(separator: "\n") + "\n… \(lines.count - maxDiffLines) more diff lines"
    }

    public static func apply(_ edits: [[String: Any]], to base: String) throws -> String {
        guard edits.count <= maxEdits else {
            throw LoomToolError("at most \(maxEdits) edits at a time; send the whole source with loom_write_screen instead")
        }
        var text = base
        for (index, edit) in edits.enumerated() {
            let number = index + 1
            if let operation = edit["op"] as? String {
                guard operation != "restore", let fields = edit as? [String: String] else {
                    throw LoomToolError("Invalid structural edit")
                }
                text = try (LoomCompilation.editSource ?? LoomElementSource.edit)(text, fields)
                continue
            }
            guard let old = edit["old"] as? String, !old.isEmpty else {
                throw LoomToolError("edit \(number) has no old text")
            }
            let new = (edit["new"] as? String) ?? ""
            guard let first = text.range(of: old) else {
                throw LoomToolError("edit \(number): old text is not in the screen; copy it exactly from loom_read_screen, including spaces")
            }
            if text.range(of: old, range: text.index(after: first.lowerBound)..<text.endIndex) != nil {
                throw LoomToolError("edit \(number): old text occurs more than once; include more of the surrounding lines")
            }
            if old.first?.isUppercase == true, new.first?.isUppercase == true {
                let structural = ["op": "replace", "offset": String(first.lowerBound.utf16Offset(in: text)), "old": String(text[first]), "value": new]
                if let replacement = try? (LoomCompilation.editSource ?? LoomElementSource.edit)(text, structural) {
                    text = replacement
                    continue
                }
            }
            text.replaceSubrange(first, with: new)
        }
        guard text != base else { throw LoomToolError("the edits change nothing") }
        return text
    }

    public static func edit(
        file: URL,
        edits: [[String: String]],
        output: URL? = nil,
        profile: LoomHostProfile = .current,
        libraries: [LoomLibrary] = [],
        registry providedRegistry: LoomLibraries? = nil,
        trust: LoomTrust = .app,
        theme: LoomThemeVocabulary? = nil,
        compile providedCompile: ((URL, String) throws -> Document)? = nil
    ) throws -> (diff: String, source: String) {
        let base = try String(contentsOf: file, encoding: .utf8)
        guard !edits.isEmpty, edits.allSatisfy({ $0["op"] != nil }) else {
            throw LoomToolError("Expected structural operations")
        }
        let source = try apply(edits, to: base)
        if let providedCompile {
            _ = try providedCompile(file, source)
        } else {
            let baseRegistry = providedRegistry ?? LoomPortableCheck.buildRegistry(profile: profile, libraries: libraries)
            let registry = try LoomPortableCheck.fixtureRegistry(for: file, base: baseRegistry)
            let prelude = try LoomCompiler.PreparedPrelude(profile.prelude ?? "")
            _ = try LoomPortableCheck.compileScreen(file, source: source, prelude: prelude, registry: registry, trust: trust, theme: theme)
        }
        let diff = shortDiff(from: base, to: source, name: file.deletingPathExtension().lastPathComponent)
        if let output {
            let target = output.standardizedFileURL
            let original = file.standardizedFileURL
            guard target.pathExtension == "loom", !FileManager.default.fileExists(atPath: target.path) || target == original else {
                throw LoomToolError("Choose a new .loom file or the original screen")
            }
            guard try String(contentsOf: file, encoding: .utf8) == base else {
                throw LoomToolError("The screen changed")
            }
            try source.write(to: target, atomically: true, encoding: .utf8)
        }
        return (diff: diff, source: source)
    }
}

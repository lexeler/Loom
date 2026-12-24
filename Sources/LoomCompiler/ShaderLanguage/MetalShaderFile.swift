import LoomCore

public struct LoomMetalShaderFile {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let file: String
        public let line: Int
        public let message: String

        public var description: String { "\(file):\(line): \(message)" }
    }

    public struct Shader {
        public let name: String
        public let kind: LoomShaderKind?
        public let file: String
        public let line: Int
        public let helpers: [String]
        public let source: String
        public let isLoomFunction: Bool
        public let result: Result<LoomShaderProgram, Problem>

        public var block: String { "shader \(name) \"\"\"\n\(source)\n\"\"\"\n" }
    }

    private struct Piece {
        enum Kind {
            case entry(LoomShaderKind?), function, prototype, constant, type, stage(String)
        }

        var kind: Kind
        var name: String
        var words: Set<String>
        var text: String
        var file: String
        var line: Int
        var first: Int
        var isConditional: Bool
    }

    private struct Macro {
        var value: String
        var file: String
        var line: Int
        var problem: String?
    }

    private static let maxExpanded = 1 << 18
    private static let provided = ["metal_stdlib", "metal_math", "metal_geometric", "metal_common", "metal_texture", "metal_matrix", "simd/simd.h", "LoomShaderHeader.metal"]
    private static let stages: Set<String> = ["fragment", "vertex", "kernel"]
    private static let dropped = ["__attribute__((unused))", "[[maybe_unused]]", "metal::"]

    public private(set) var shaders: [Shader] = []
    private var pieces: [Piece] = []
    private var macros: [String: Macro] = [:]
    private var missing: [String] = []

    public init(_ source: String, file: String, include: (String) -> String? = { _ in nil }) throws {
        var seen: Set<String> = []
        try read(source, file, false, include, &seen)
        for (index, piece) in pieces.enumerated() {
            switch piece.kind {
            case let .entry(kind): shaders.append(shader(index, kind))
            case let .stage(stage):
                let reason = "a plain \(stage) function; a shader block holds a LOOM_ function, such as LOOM_FILL"
                shaders.append(Shader(name: piece.name, kind: nil, file: piece.file, line: piece.line, helpers: [], source: "", isLoomFunction: false,
                                      result: .failure(Problem(file: piece.file, line: piece.line, message: reason))))
            default: break
            }
        }
    }

    private mutating func read(_ source: String, _ file: String, _ isConditional: Bool, _ include: (String) -> String?, _ seen: inout Set<String>) throws {
        guard seen.insert(file).inserted else { return }
        let bytes = Array(source.utf8)
        var i = 0, line = 1, comment: (at: Int, line: Int)?, conditions = [isConditional], guarded: String?
        func problem(_ message: String, _ line: Int) -> Problem { Problem(file: file, line: line, message: message) }
        func skipComment() throws -> Bool {
            guard i + 1 < bytes.count, bytes[i] == 47, bytes[i + 1] == 47 || bytes[i + 1] == 42 else { return false }
            let start = line, isLine = bytes[i + 1] == 47
            i += 2
            while i < bytes.count {
                if isLine, bytes[i] == 10 { return true }
                if !isLine, bytes[i] == 42, i + 1 < bytes.count, bytes[i + 1] == 47 {
                    i += 2
                    return true
                }
                if bytes[i] == 10 { line += 1 }
                i += 1
            }
            if !isLine { throw problem("a comment has no end", start) }
            return true
        }
        var blank = false
        while i < bytes.count {
            let byte = bytes[i]
            if byte == 10 {
                if blank { comment = nil }
                blank = true
                line += 1
                i += 1
                continue
            }
            if byte == 32 || byte == 9 || byte == 13 || byte == 59 {
                i += 1
                continue
            }
            blank = false
            let start = i, first = line
            if try skipComment() {
                if comment == nil { comment = (start, first) }
                continue
            }
            if byte == 35 {
                var text: [UInt8] = []
                while i < bytes.count, bytes[i] != 10 || text.last == 92 {
                    if bytes[i] == 10 {
                        text[text.count - 1] = 32
                        line += 1
                    } else if bytes[i] != 13 {
                        text.append(bytes[i])
                    }
                    i += 1
                }
                comment = nil
                guard let directive = Self.withoutComments(text.dropFirst()) else { throw problem("a comment that starts in a # line has to end there", first) }
                let words = directive.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
                switch words.first {
                case "include", "import":
                    let path = words.dropFirst().joined(separator: " ").filter { !"<>\"".contains($0) }
                    guard !Self.provided.contains(where: { path == $0 || path.hasSuffix("/" + $0) }) else { break }
                    let place = (file.lastIndex(of: "/").map { String(file[...$0]) } ?? "") + path
                    if let text = include(place) { try read(text, place, conditions.contains(true), include, &seen) } else { missing.append(path) }
                case "define":
                    guard let name = words.dropFirst().first else { break }
                    if name == guarded, words.count == 2 {
                        conditions[conditions.count - 1] = false
                    } else {
                        define(name, words.dropFirst(2).joined(separator: " "), file, first, conditions.contains(true))
                    }
                case "undef":
                    guard let name = words.dropFirst().first, let macro = macros[name], macro.problem == nil else { break }
                    macros[name]?.problem = "\(name) loses its value again at \(file):\(first), but a shader block has one value for each name"
                case "ifndef":
                    guarded = words.dropFirst().first
                    conditions.append(true)
                    continue
                case "if", "ifdef": conditions.append(true)
                case "endif" where conditions.count > 1: conditions.removeLast()
                default: break
                }
                guarded = nil
                continue
            }
            var depth = 0, last: UInt8 = 0, isFunction = false, ended = false
            while i < bytes.count, !ended {
                if try skipComment() { continue }
                let byte = bytes[i]
                switch byte {
                case 10: line += 1
                case 40, 91: depth += 1
                case 123:
                    if depth == 0, last == 41 { isFunction = true }
                    depth += 1
                case 41, 93, 125:
                    depth -= 1
                    guard depth >= 0 else { throw problem("a bracket closes nothing", line) }
                    ended = depth == 0 && byte == 125 && isFunction
                case 59: ended = depth == 0
                default: break
                }
                if byte > 32 { last = byte }
                i += 1
            }
            guard ended else { throw problem("a declaration has no end", first) }
            let body = String(decoding: bytes[start..<i], as: UTF8.self), from = comment?.at ?? start
            let piece = Self.piece(body, isFunction, String(decoding: bytes[from..<i], as: UTF8.self), file, first, comment?.line ?? first, conditions.contains(true))
            if let piece { pieces.append(piece) }
            if let hidden = Self.hidden(body, piece) { throw problem(hidden, first) }
            comment = nil
        }
    }

    private mutating func define(_ text: String, _ value: String, _ file: String, _ line: Int, _ isConditional: Bool) {
        let name = String(text.prefix { $0 != "(" })
        var macro = Macro(value: value, file: file, line: line)
        if let known = macros[name], known.problem != nil {
            macro = known
        } else if name != text {
            macro.problem = "\(name) is a macro with parameters; write it as a function"
        } else if isConditional {
            macro.problem = "\(name) is inside #if, which a shader block can't have"
        } else if let other = macros[name], other.value != value {
            macro.problem = "\(name) is defined twice, the first time at \(other.file):\(other.line)"
        }
        macros[name] = macro
    }

    private static func withoutComments(_ text: ArraySlice<UInt8>) -> String? {
        var out: [UInt8] = [], i = text.startIndex
        while i < text.endIndex {
            guard text[i] == 47, i + 1 < text.endIndex, text[i + 1] == 47 || text[i + 1] == 42 else {
                out.append(text[i])
                i += 1
                continue
            }
            if text[i + 1] == 47 { break }
            i += 3
            while i < text.endIndex, !(text[i] == 47 && text[i - 1] == 42) { i += 1 }
            guard i < text.endIndex else { return nil }
            out.append(32)
            i += 1
        }
        return String(decoding: out, as: UTF8.self)
    }

    private static func isWord(_ byte: UInt8) -> Bool { byte == 95 || (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte) }

    private static func words(_ text: String) -> [(word: String, next: UInt8)] {
        let bytes = Array(text.utf8)
        var out: [(String, UInt8)] = [], i = 0
        while i < bytes.count {
            if bytes[i] == 47, i + 1 < bytes.count, bytes[i + 1] == 47 || bytes[i + 1] == 42 {
                let isLine = bytes[i + 1] == 47
                i += 2
                while i < bytes.count, isLine ? bytes[i] != 10 : !(bytes[i] == 47 && bytes[i - 1] == 42) { i += 1 }
                i += 1
                continue
            }
            guard isWord(bytes[i]) else {
                i += 1
                continue
            }
            let start = i
            while i < bytes.count, isWord(bytes[i]) || bytes[i] == 46 && (48...57).contains(bytes[start]) { i += 1 }
            var next = i
            while next < bytes.count, bytes[next] <= 32 { next += 1 }
            if !(48...57).contains(bytes[start]) { out.append((String(decoding: bytes[start..<i], as: UTF8.self), next < bytes.count ? bytes[next] : 0)) }
        }
        return out
    }

    private static func hidden(_ body: String, _ piece: Piece?) -> String? {
        if case .entry? = piece?.kind { return nil }
        let words = words(body), head = words.first?.word
        if head == "namespace" || head == "extern" && body.contains("{") { return "\(head!) with a block; a shader block can't have it, so move its functions out of it" }
        let entry = words.first { word in word.next == 40 && LoomShaderKind.allCases.contains { "LOOM_" + $0.macro == word.word } }
        return entry.map { "\($0.word) has to start a declaration of its own" }
    }

    private static func piece(_ body: String, _ isFunction: Bool, _ text: String, _ file: String, _ line: Int, _ first: Int, _ isConditional: Bool) -> Piece? {
        let words = words(dropped.reduce(body) { replaced($0, $1, "") }), names = Set(words.map(\.word))
        guard let head = words.first?.word, head != "using" || words.dropFirst().first?.word != "namespace" else { return nil }
        func made(_ kind: Piece.Kind, _ name: String?) -> Piece? {
            name.map { Piece(kind: kind, name: $0, words: names.subtracting([$0]), text: text, file: file, line: line, first: first, isConditional: isConditional) }
        }
        if head.hasPrefix("LOOM_"), words[0].next == 40, isFunction {
            return made(.entry(LoomShaderKind.allCases.first { "LOOM_" + $0.macro == head }), words.dropFirst().first?.word)
        }
        if head == "struct" || head == "enum" || head == "typedef" || head == "using" || head == "class" || head == "union" || head == "template" {
            return made(.type, head == "typedef" ? words.last?.word : words.dropFirst().first?.word)
        }
        let called = words.first { $0.next == 40 }?.word
        if isFunction { return made(stages.contains(head) ? .stage(head) : .function, called) }
        if words.contains(where: { $0.word == "constant" || $0.word == "constexpr" || $0.word == "const" }) {
            return made(.constant, words.first { $0.next == 61 || $0.next == 91 || $0.next == 59 }?.word)
        }
        return made(.prototype, called)
    }

    private func shader(_ index: Int, _ kind: LoomShaderKind?) -> Shader {
        let entry = pieces[index]
        var needed: [Int] = [], state = [index: 1], problem: Problem?
        func fail(_ file: String, _ line: Int, _ message: String) {
            if problem == nil { problem = Problem(file: file, line: line, message: message) }
        }
        func visit(_ index: Int) {
            let piece = pieces[index]
            if piece.isConditional { fail(piece.file, piece.line, "\(piece.name) is inside #if, which a shader block can't have") }
            var words = piece.words, open = words
            while let word = open.popFirst() {
                guard let macro = macros[word] else { continue }
                if let message = macro.problem { fail(macro.file, macro.line, message) }
                let more = Set(Self.words(macro.value).map(\.word)).subtracting(words)
                words.formUnion(more)
                open.formUnion(more)
            }
            for (at, other) in pieces.enumerated() where at != index && state[at] == nil && words.contains(other.name) {
                switch other.kind {
                case .function, .constant, .type:
                    state[at] = 1
                    visit(at)
                    needed.append(at)
                case .entry, .prototype, .stage: continue
                }
            }
        }
        visit(index)
        let order = pieces.contains { if case .prototype = $0.kind { true } else { false } } ? needed : needed.sorted()
        var lines: [(file: String, line: Int)] = [], texts: [String] = []
        for piece in order.map({ pieces[$0] }) + [entry] {
            guard let text = plain(piece.text) else {
                fail(piece.file, piece.line, "\(piece.name) is longer than \(Self.maxExpanded / 1024) KB once its macros are replaced")
                break
            }
            for offset in 0...text.utf8.count(where: { $0 == 10 }) { lines.append((piece.file, piece.first + offset)) }
            texts.append(text)
        }
        let source = texts.joined(separator: "\n"), helpers = order.map { pieces[$0].name }
        func made(_ result: Result<LoomShaderProgram, Problem>) -> Shader {
            Shader(name: entry.name, kind: kind, file: entry.file, line: entry.line, helpers: helpers, source: source, isLoomFunction: true, result: result)
        }
        if source.contains("\"\"\"") { fail(entry.file, entry.line, "three quotes in a row would end the shader block") }
        if let problem { return made(.failure(problem)) }
        do {
            return made(.success(try LoomShaderLanguage.compile(source, name: entry.name)))
        } catch let error as ShaderLanguageError {
            let place = lines.indices.contains(error.line - 1) ? lines[error.line - 1] : (entry.file, entry.line)
            let hint = missing.isEmpty ? "" : " (not found: \(missing.joined(separator: ", ")))"
            return made(.failure(Problem(file: place.0, line: place.1, message: error.message + hint)))
        } catch {
            return made(.failure(Problem(file: entry.file, line: entry.line, message: "\(error)")))
        }
    }

    private func plain(_ text: String) -> String? {
        var text = text
        for word in Self.dropped { text = Self.replaced(text, word, "") }
        for _ in 0...macros.count {
            let used = Set(Self.words(text).map(\.word)).intersection(macros.keys)
            guard !used.isEmpty else { break }
            for name in used.sorted() {
                let value = macros[name]!.value, single = value.utf8.allSatisfy { Self.isWord($0) || $0 == 46 }
                text = Self.replaced(text, name, single ? value : " \(value) ")
                guard text.utf8.count <= Self.maxExpanded else { return nil }
            }
        }
        return text
    }

    private static func replaced(_ text: String, _ word: String, _ value: String) -> String {
        let bytes = Array(text.utf8), wanted = Array(word.utf8), starts = wanted.first.map(isWord) ?? false, ends = wanted.last.map(isWord) ?? false
        var out: [UInt8] = [], i = 0
        while i < bytes.count {
            let fits = bytes[i...].starts(with: wanted) && !(starts && i > 0 && (isWord(bytes[i - 1]) || bytes[i - 1] == 46)) && !(ends && i + wanted.count < bytes.count && isWord(bytes[i + wanted.count]))
            if fits {
                out += Array(value.utf8)
                i += wanted.count
            } else {
                out.append(bytes[i])
                i += 1
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
}

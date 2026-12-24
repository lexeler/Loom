import Foundation

package struct LoomDocumentNames {
    package enum Kind: Equatable {
        case component, function, state, constant, type, enumeration, resource, handler, parameter, local, importedName
    }

    package struct Declaration: Equatable {
        package let name: String
        package let kind: Kind
        package let range: Range<Int>
        package let extent: Range<Int>
        package let depth: Int
        fileprivate let scope: Range<Int>
    }

    package struct Import: Equatable {
        package let path: String
        package let alias: String?
        package let pathRange: Range<Int>
    }

    package struct Reference: Equatable {
        package let name: String
        package let range: Range<Int>
        package let owner: String?
    }

    package private(set) var declarations: [Declaration] = []
    package private(set) var imports: [Import] = []
    package private(set) var references: [Reference] = []
    private var indices: [String: [Int]] = [:]

    package init(_ source: String) {
        var scan = Scan(source)
        scan.run()
        declarations = scan.declarations.sorted { $0.range.lowerBound < $1.range.lowerBound }
        imports = scan.imports
        references = scan.references
        for index in declarations.indices { indices[declarations[index].name, default: []].append(index) }
    }

    package func exported(_ name: String) -> Declaration? {
        declarations.first { $0.depth == 0 && $0.name == name && $0.kind != .handler && $0.kind != .importedName }
    }

    package func reference(at offset: Int) -> Reference? {
        references.first { $0.range.lowerBound <= offset && offset <= $0.range.upperBound }
    }

    package func importPath(at offset: Int) -> Import? {
        imports.first { $0.pathRange.lowerBound <= offset && offset <= $0.pathRange.upperBound }
    }

    package func declaration(of reference: Reference) -> Declaration? {
        guard reference.owner == nil else { return nil }
        let place = reference.range.lowerBound
        var best: Declaration?
        for item in (indices[reference.name] ?? []).lazy.map({ declarations[$0] }) {
            if item.range == reference.range { return item }
            guard item.kind != .handler else { continue }
            guard item.scope.contains(place), item.depth == 0 || item.range.lowerBound <= place else { continue }
            guard let current = best else {
                best = item
                continue
            }
            if item.scope.count < current.scope.count || item.scope == current.scope && item.depth > 0 && item.range.lowerBound > current.range.lowerBound { best = item }
        }
        return best
    }

    private struct Piece {
        enum Kind: Equatable { case word(String), symbol(String), text(String), value, end }
        let kind: Kind
        let range: Range<Int>
        let line: Int
    }

    private struct Scan {
        private static let wordsBeforeAName: [String: Kind] = [
            "component": .component, "func": .function, "state": .state, "let": .constant, "var": .state, "type": .type, "enum": .enumeration,
            "shader": .resource, "voxels": .resource, "pixels": .resource, "tilemap": .resource, "spritesheet": .resource, "on": .handler
        ]
        private static let openers: Set<String> = ["(", "[", "{"]
        private static let closers: Set<String> = [")", "]", "}"]
        private static let maxDeclarations = 20_000
        private static let maxNames = 64
        private static let maxHeader = 1024

        private let count: Int
        private var pieces: [Piece] = []
        private var partner: [Int: Int] = [:]
        private var opening: [Int: Int] = [:]
        private var blocks: [(open: Int, close: Int)] = []
        private var declared: Set<Int> = []
        private var depths: [Int] = []
        private var ends: [Int] = []
        private var nextBlocks: [Int?] = []
        var declarations: [Declaration] = []
        var imports: [Import] = []
        var references: [Reference] = []

        init(_ source: String) {
            count = source.utf16.count
            append(LoomSyntax.lexed(source).tokens, level: 0)
            pieces.append(Piece(kind: .end, range: count..<count, line: .max))
        }

        private mutating func append(_ tokens: [Token], level: Int) {
            for token in tokens {
                let range = token.loc.offset..<max(token.loc.offset, token.end)
                switch token.kind {
                case let .ident(name): pieces.append(Piece(kind: .word(name), range: range, line: token.loc.line))
                case let .symbol(symbol): pieces.append(Piece(kind: .symbol(symbol), range: range, line: token.loc.line))
                case .number: pieces.append(Piece(kind: .value, range: range, line: token.loc.line))
                case let .string(text):
                    guard !token.interpolations.isEmpty, level < 8 else {
                        pieces.append(Piece(kind: .text(text), range: range, line: token.loc.line))
                        continue
                    }
                    for (part, start) in zip(text.split(separator: "\u{1}", omittingEmptySubsequences: false).dropFirst(), token.interpolations) {
                        var lexer = Lexer(part.prefix { $0 != "\u{2}" }, offsetBase: start.offset, line: start.line)
                        let inner = (try? lexer.tokens()) ?? lexer.produced
                        pieces.append(Piece(kind: .symbol("("), range: start.offset..<start.offset, line: start.line))
                        append(inner, level: level + 1)
                        pieces.append(Piece(kind: .symbol(")"), range: range.upperBound..<range.upperBound, line: start.line))
                    }
                case .eof: break
                }
            }
        }

        private func word(_ index: Int) -> String? {
            guard pieces.indices.contains(index), case let .word(name) = pieces[index].kind else { return nil }
            return name
        }

        private func isSymbol(_ symbol: String, _ index: Int) -> Bool {
            pieces.indices.contains(index) && pieces[index].kind == .symbol(symbol)
        }

        private mutating func pair() {
            var open: [Int] = []
            for index in pieces.indices {
                if case let .symbol(symbol) = pieces[index].kind, Self.closers.contains(symbol), let start = open.popLast() {
                    partner[start] = index
                    opening[index] = start
                }
                depths.append(open.count)
                if case let .symbol(symbol) = pieces[index].kind, Self.openers.contains(symbol) { open.append(index) }
            }
        }

        private func end(ofBlockAt open: Int) -> Int {
            partner[open] ?? pieces.count - 1
        }

        private mutating func findEnds() {
            let last = pieces.count - 1
            ends = Array(repeating: last, count: pieces.count)
            nextBlocks = Array(repeating: nil, count: pieces.count)
            var stops = [last], blocks: [Int?] = [nil]
            for index in pieces.indices.reversed() {
                let depth = depths[index]
                while stops.count > depth + 1 {
                    stops.removeLast()
                    blocks.removeLast()
                }
                while stops.count < depth + 1 {
                    stops.append(min(index + 1, last))
                    blocks.append(nil)
                }
                ends[index] = stops[depth]
                nextBlocks[index] = isSymbol("{", index) ? index : blocks[depth]
                let isNewLine = index > 0 && pieces[index].line > pieces[index - 1].line && word(index) != nil
                blocks[depth] = isNewLine ? nil : nextBlocks[index]
                if isSymbol(",", index) || isSymbol(";", index) || isNewLine && !isOperator(index - 1) { stops[depth] = index }
            }
        }

        private func namesInARow(from index: Int) -> [Int] {
            var at = index, found: [Int] = []
            while word(at) != nil, word(at) != "in", found.count < Self.maxNames {
                found.append(at)
                guard isSymbol(",", at + 1) else { break }
                at += 2
            }
            return found
        }

        private func isOperator(_ index: Int) -> Bool {
            guard case let .symbol(symbol) = pieces[index].kind else { return false }
            return !Self.closers.contains(symbol)
        }

        private mutating func declare(_ index: Int, _ kind: Kind, extent: Range<Int>, scope: Range<Int>? = nil) {
            guard declarations.count < Self.maxDeclarations, let name = word(index), declared.insert(pieces[index].range.lowerBound).inserted else { return }
            let enclosing = scope ?? self.enclosing(index)
            let depth = scope == nil ? depths[index] : max(1, depths[index])
            declarations.append(Declaration(name: name, kind: kind, range: pieces[index].range, extent: extent, depth: depth, scope: enclosing))
        }

        private func enclosing(_ index: Int) -> Range<Int> {
            guard depths[index] > 0 else { return 0..<count + 1 }
            guard let block = blocks.last else { return 0..<count + 1 }
            return pieces[block.open].range.lowerBound..<pieces[block.close].range.upperBound + 1
        }

        private func names(from open: Int) -> [Int] {
            let close = end(ofBlockAt: open)
            var found: [Int] = [], at = open + 1
            while at < close, found.count < Self.maxNames {
                if word(at) != nil, at == open + 1 || isSymbol(",", at - 1) { found.append(at) }
                at = max(at, partner[at] ?? at) + 1
            }
            return found
        }

        mutating func run() {
            pair()
            findEnds()
            var fields: [ClosedRange<Int>] = []
            var labels: Set<Int> = []
            var index = 0
            while index < pieces.count {
                defer { index += 1 }
                while let last = blocks.last, last.close < index { blocks.removeLast() }
                if isSymbol("{", index) {
                    let close = end(ofBlockAt: index)
                    blocks.append((index, close))
                    let found = namesInARow(from: index + 1), at = (found.last ?? index) + 1
                    if word(at) == "in", !found.isEmpty, depths[at] == depths[index] + 1 {
                        for name in found { declare(name, .parameter, extent: pieces[name].range, scope: scope(index, close)) }
                    }
                    continue
                }
                if index > 0, isSymbol("=>", index) {
                    let last = ends[index], start: Int, found: [Int]
                    if isSymbol(")", index - 1), let open = opening[index - 1] {
                        (start, found) = (open, names(from: open))
                    } else {
                        (start, found) = (index - 1, [index - 1])
                    }
                    for name in found { declare(name, .parameter, extent: pieces[name].range, scope: scope(start, last - 1)) }
                    continue
                }
                guard let current = word(index), !isSymbol(".", index - 1), !isSymbol("?.", index - 1) else { continue }
                switch current {
                case "import":
                    guard index == 0 || !isSymbol("(", index - 1) else { continue }
                    if case let .text(path) = pieces[min(index + 1, pieces.count - 1)].kind {
                        imports.append(Import(path: path, alias: nil, pathRange: pieces[index + 1].range))
                    } else if let alias = word(index + 1), word(index + 2) == "from", case let .text(path) = pieces[min(index + 3, pieces.count - 1)].kind {
                        imports.append(Import(path: path, alias: alias, pathRange: pieces[index + 3].range))
                        declare(index + 1, .importedName, extent: pieces[index].range.lowerBound..<pieces[index + 3].range.upperBound)
                    }
                case "for":
                    let found = namesInARow(from: index + 1), at = (found.last ?? index) + 1
                    guard word(at) == "in", at + 1 < pieces.count, let open = nextBlocks[at + 1] else { continue }
                    for name in found { declare(name, .local, extent: pieces[name].range, scope: scope(index, end(ofBlockAt: open))) }
                case "catch":
                    guard word(index + 1) != nil, isSymbol("{", index + 2) else { continue }
                    declare(index + 1, .local, extent: pieces[index + 1].range, scope: scope(index, end(ofBlockAt: index + 2)))
                case "slot":
                    guard word(index + 1) != nil, isSymbol("(", index + 2) else { continue }
                    let close = end(ofBlockAt: index + 2)
                    guard isSymbol("{", close + 1) else { continue }
                    for name in names(from: index + 2) { declare(name, .parameter, extent: pieces[name].range, scope: scope(index, end(ofBlockAt: close + 1))) }
                default:
                    guard let kind = Self.wordsBeforeAName[current], word(index + 1) != nil, !isSymbol(":", index + 1), depths[index] == 0 || [.state, .constant, .component, .function].contains(kind) else { continue }
                    let last: Int
                    var parameters: [Int] = []
                    switch kind {
                    case .component, .function, .handler:
                        var at = index + 2
                        let limit = min(pieces.count - 1, index + Self.maxHeader)
                        if isSymbol("<", at) { while at < limit, !isSymbol("(", at) { at += 1 } }
                        if isSymbol("(", at) {
                            parameters = names(from: at)
                            at = end(ofBlockAt: at) + 1
                        }
                        if kind == .handler, !isSymbol("{", at) { continue }
                        while at < limit, !isSymbol("{", at), !isSymbol("=", at), pieces[at].line == pieces[at - 1].line { at += 1 }
                        let header = max(index + 1, at - 1)
                        last = isSymbol("{", at) ? end(ofBlockAt: at) : isSymbol("=", at) ? ends[at] - 1 : header
                    case .type, .enumeration:
                        guard isSymbol("{", index + 2) else { continue }
                        last = end(ofBlockAt: index + 2)
                        fields.append(index + 2...last)
                    default:
                        last = max(index + 1, ends[index + 1] - 1)
                    }
                    let start = pieces[index].range.lowerBound
                    let isNested = depths[index] > 0
                    declare(index + 1, isNested && kind != .component && kind != .function ? .local : kind, extent: start..<max(start, pieces[last].range.upperBound))
                    for name in parameters { declare(name, .parameter, extent: pieces[name].range, scope: scope(index, last)) }
                }
            }
            for index in pieces.indices where word(index) != nil && isSymbol(":", index + 1) && (isSymbol("(", index - 1) || isSymbol(",", index - 1) || isSymbol("{", index - 1)) {
                labels.insert(pieces[index].range.lowerBound)
            }
            var field = 0
            for index in pieces.indices {
                while field < fields.count, fields[field].upperBound < index { field += 1 }
                guard let name = word(index) else { continue }
                let range = pieces[index].range
                if declared.contains(range.lowerBound) {
                    references.append(Reference(name: name, range: range, owner: nil))
                    continue
                }
                if field < fields.count, fields[field].contains(index), !isSymbol(":", index - 1), !isSymbol("[", index - 1) { continue }
                if labels.contains(range.lowerBound) { continue }
                if isSymbol(".", index - 1) || isSymbol("?.", index - 1) {
                    if isSymbol(".", index - 1), let owner = word(index - 2), !isSymbol(".", index - 3), !isSymbol("?.", index - 3) {
                        references.append(Reference(name: name, range: range, owner: owner))
                    }
                } else {
                    references.append(Reference(name: name, range: range, owner: nil))
                }
            }
        }

        private func scope(_ first: Int, _ last: Int) -> Range<Int> {
            let start = pieces[first].range.lowerBound
            return start..<max(start, pieces[max(first, min(last, pieces.count - 1))].range.upperBound) + 1
        }
    }
}

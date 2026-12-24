import Foundation
import LoomCompiler

struct CodeEdit: Equatable {
    var text: String?
    var range: NSRange?
    var selection: NSRange?
}

struct CodeTyping {
    enum Syntax {
        case loom, json, plain
    }

    private enum Context {
        case code, quoted, literal
    }

    static let pairs: [Character: Character] = ["(": ")", "[": "]", "{": "}"]
    static let closers: Set<Character> = [")", "]", "}"]
    static let indentWidth = 4
    static let bracketScanLimit = 4096
    private static let closingUnits: [UInt16: UInt16] = [40: 41, 91: 93, 123: 125]
    private static let openingUnits: [UInt16: UInt16] = [41: 40, 93: 91, 125: 123]

    let source: String
    let syntax: Syntax
    private let text: NSString

    init(_ source: String, syntax: Syntax) {
        self.source = source
        self.syntax = syntax
        text = source as NSString
    }

    private func character(at index: Int) -> Character? {
        guard index >= 0, index < text.length, let scalar = Unicode.Scalar(text.character(at: index)) else { return nil }
        return Character(scalar)
    }

    func insertion(of typed: Character, at caret: Int) -> CodeEdit {
        let next = character(at: caret)
        let closer = Self.closers.contains(typed)
        let freeAfter = next.map { $0.isWhitespace || Self.closers.contains($0) || $0 == "," || $0 == "." } ?? true
        let needsContext = (closer && syntax != .plain && (next == typed || character(at: caret - 1) == " "))
            || (typed == "\"" && (next == typed || freeAfter)) || (Self.pairs[typed] != nil && freeAfter)
        let context = needsContext ? self.context(at: caret) : .code
        let inside = NSRange(location: caret + 1, length: 0)
        if next == typed && ((closer && context == .code) || (typed == "\"" && context == .quoted)) {
            return CodeEdit(selection: inside)
        }
        guard context == .code else { return CodeEdit(text: String(typed)) }
        if let close = Self.pairs[typed], freeAfter {
            return CodeEdit(text: String(typed) + String(close), selection: inside)
        }
        if typed == "\"" && freeAfter {
            return CodeEdit(text: "\"\"", selection: inside)
        }
        if closer {
            let start = text.lineRange(for: NSRange(location: caret, length: 0)).location
            let head = NSRange(location: start, length: caret - start)
            if head.length > 0, text.substring(with: head).allSatisfy({ $0 == " " }) {
                return CodeEdit(text: String(repeating: " ", count: max(0, head.length - Self.indentWidth)) + String(typed), range: head)
            }
        }
        return CodeEdit(text: String(typed))
    }

    func emptyPair(around caret: Int) -> NSRange? {
        guard let before = character(at: caret - 1), let after = character(at: caret),
              Self.pairs[before] == after || (before == "\"" && after == "\""),
              syntax != .loom || before != "\"" || character(at: caret + 1) != "\"",
              syntax == .plain || context(at: caret - 1) == .code else { return nil }
        return NSRange(location: caret - 1, length: 2)
    }

    func newline(at caret: Int) -> CodeEdit {
        let lineRange = text.lineRange(for: NSRange(location: caret, length: 0))
        let end = NSMaxRange(lineRange)
        let boundary = end > 0 && text.character(at: end - 1) == 10 ? end : lineRange.location
        let newline = boundary >= 2 && text.character(at: boundary - 2) == 13 && text.character(at: boundary - 1) == 10 ? "\r\n" : "\n"
        let line = text.substring(with: NSRange(location: lineRange.location, length: caret - lineRange.location))
        let indent = String(line.prefix { $0 == " " || $0 == "\t" })
        let opens = line.trimmingCharacters(in: .whitespaces).last.map { Self.pairs[$0] != nil } == true
            && (syntax == .plain || context(at: caret) == .code)
        guard opens else { return CodeEdit(text: newline + indent) }
        let inner = newline + indent + String(repeating: " ", count: Self.indentWidth)
        guard let next = character(at: caret), Self.closers.contains(next) else { return CodeEdit(text: inner) }
        return CodeEdit(text: inner + newline + indent, selection: NSRange(location: caret + inner.utf16.count, length: 0))
    }

    func commentToggle(_ selection: NSRange) -> CodeEdit {
        let range = text.lineRange(for: selection)
        let block = text.substring(with: range)
        var lines: [(content: Substring, ending: Substring)] = []
        var start = block.startIndex
        for index in block.indices where block[index].isNewline {
            let next = block.index(after: index)
            lines.append((block[start..<index], block[index..<next]))
            start = next
        }
        if start < block.endIndex { lines.append((block[start...], "")) }
        let filled = lines.map { $0.content }.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let commented = !filled.isEmpty && filled.allSatisfy { $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
        let indent = filled.map { $0.prefix { $0 == " " }.count }.min() ?? 0
        var replaced = ""
        for (line, ending) in lines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                replaced += line
            } else if commented, let marker = line.range(of: "//") {
                let tail = line[marker.upperBound...]
                replaced += line[..<marker.lowerBound]
                replaced += tail.first == " " ? tail.dropFirst() : tail
            } else {
                let index = line.index(line.startIndex, offsetBy: indent)
                replaced += line[..<index] + "// " + line[index...]
            }
            replaced += ending
        }
        return CodeEdit(text: replaced, range: range, selection: NSRange(location: range.location, length: replaced.utf16.count))
    }

    func imports(_ library: String, replacing selection: NSRange = NSRange()) -> Bool {
        if syntax == .loom {
            let remaining = selection.length == 0 ? source : text.replacingCharacters(in: selection, with: " ")
            return LoomCompletion.imports(library, in: remaining)
        }
        return source.split(whereSeparator: { $0.isNewline }).contains { line in
            line.trimmingCharacters(in: .whitespaces) == "import \(library)"
        }
    }

    func libraryImport(_ library: String, preserving selection: NSRange) -> CodeEdit {
        var position = 0
        var insertion = 0
        var separator = "\n"
        var needsLeadingSeparator = false
        while position < text.length {
            let range = text.lineRange(for: NSRange(location: position, length: 0))
            let line = text.substring(with: range)
            let ending = line.last.flatMap { $0.isNewline ? String($0) : nil }
            let content = line.trimmingCharacters(in: .whitespacesAndNewlines)
            separator = ending ?? separator
            if selection.length > 0, NSMaxRange(range) > selection.location { break }
            if content.hasPrefix("import ") || content.hasPrefix("import\t") {
                insertion = NSMaxRange(range)
                needsLeadingSeparator = ending == nil
            } else if !content.isEmpty && !content.hasPrefix("//") {
                break
            }
            position = NSMaxRange(range)
        }
        let declaration: String
        if imports(library, replacing: selection) {
            guard syntax == .loom, needsLeadingSeparator, insertion == selection.location else { return CodeEdit() }
            declaration = separator
        } else {
            if syntax == .loom, !needsLeadingSeparator, context(at: insertion) != .code { insertion = 0 }
            declaration = (needsLeadingSeparator ? separator : "") + "import " + library + separator
        }
        var caret = selection
        if insertion <= caret.location { caret.location += declaration.utf16.count }
        return CodeEdit(text: declaration, range: NSRange(location: insertion, length: 0), selection: caret)
    }

    static func caret(inInserted snippet: String) -> Int? {
        let text = snippet as NSString
        let openParen = text.range(of: "(")
        let openQuote = text.range(of: "\"\"")
        if openQuote.location != NSNotFound && (openParen.location == NSNotFound || openQuote.location < openParen.location + 2) {
            return openQuote.location + 1
        }
        if openParen.location != NSNotFound, snippet.hasSuffix(")") {
            let firstArgument = text.range(of: ": ", options: [], range: NSRange(location: openParen.location, length: text.length - openParen.location))
            return firstArgument.location != NSNotFound ? firstArgument.location + 2 : openParen.location + 1
        }
        let brace = text.range(of: "{  }")
        return brace.location != NSNotFound ? brace.location + 2 : nil
    }

    func matchingBrackets(at caret: Int, ignoring isIgnored: (Int) -> Bool) -> (Int, Int)? {
        let length = text.length
        guard length > 1 else { return nil }
        for index in [caret - 1, caret] where index >= 0 && index < length {
            let unit = text.character(at: index)
            let step: Int
            let partner: UInt16
            if let close = Self.closingUnits[unit] {
                (step, partner) = (1, close)
            } else if let open = Self.openingUnits[unit] {
                (step, partner) = (-1, open)
            } else {
                continue
            }
            guard !isIgnored(index) else { continue }
            let last = step > 0 ? min(length - 1, index + Self.bracketScanLimit) : max(0, index - Self.bracketScanLimit)
            var depth = 1
            for other in stride(from: index + step, through: last, by: step) {
                let current = text.character(at: other)
                if current == unit, !isIgnored(other) {
                    depth += 1
                } else if current == partner, !isIgnored(other) {
                    depth -= 1
                    if depth == 0 { return (min(index, other), max(index, other)) }
                }
            }
        }
        return nil
    }

    private func context(at offset: Int) -> Context {
        if syntax == .plain { return LoomCompletion.isInString(source, at: offset) ? .quoted : .code }
        let json = syntax == .json
        guard offset > 0, offset <= text.length else { return .code }
        let bytes = Array(text.substring(to: offset).utf8)
        var quoted = false
        var interpolations = [Int]()
        var i = 0
        while i < bytes.count {
            let byte = bytes[i]
            i += 1
            if quoted {
                if byte == 92 {
                    guard i < bytes.count else { return .literal }
                    if !json && bytes[i] == 40 {
                        interpolations.append(1)
                        quoted = false
                    }
                    i += 1
                } else if byte == 34 || (json && (byte == 10 || byte == 13)) {
                    quoted = false
                }
                continue
            }
            switch byte {
            case 34:
                if !json && i + 1 < bytes.count && bytes[i] == 34 && bytes[i + 1] == 34 {
                    i += 2
                    while i + 2 < bytes.count && !(bytes[i] == 34 && bytes[i + 1] == 34 && bytes[i + 2] == 34) { i += 1 }
                    guard i + 2 < bytes.count else {
                        let preceding = bytes[i...].reversed().prefix { $0 == 34 }.count
                        let start = offset - preceding
                        if start + 3 <= text.length && text.substring(with: NSRange(location: start, length: 3)) == "\"\"\"" {
                            return .quoted
                        }
                        return .literal
                    }
                    i += 3
                } else {
                    quoted = true
                }
            case 47 where !json && i < bytes.count:
                if bytes[i] == 47 {
                    while i < bytes.count && bytes[i] != 10 { i += 1 }
                    guard i < bytes.count else { return .literal }
                    i += 1
                } else if bytes[i] == 42 {
                    i += 1
                    while i + 1 < bytes.count && !(bytes[i] == 42 && bytes[i + 1] == 47) { i += 1 }
                    guard i + 1 < bytes.count else { return .literal }
                    i += 2
                }
            case 40 where !interpolations.isEmpty:
                interpolations[interpolations.count - 1] += 1
            case 41 where !interpolations.isEmpty:
                interpolations[interpolations.count - 1] -= 1
                if interpolations.last == 0 {
                    interpolations.removeLast()
                    quoted = true
                }
            default: break
            }
        }
        return quoted ? .quoted : .code
    }
}

// The parts of LoomCompiler that the code editor files call, copied from Sources/LoomCompiler without a change,
// so the Swift side of the comparison runs the real editor files without building the whole compiler.
// Only `LoomCompletion.imports` is not a copy: the real one lexes and scans the whole document.
import Foundation

public struct LoomCompletionItem: Equatable {
    public let label: String
    public init(label: String) { self.label = label }
}

// SyntaxAPI.swift
public enum LoomSyntax {
    public static func range(_ source: String, line: Int, column: Int) -> NSRange {
        guard line > 0 else { return NSRange(location: 0, length: 0) }
        let utf8 = source.utf8
        var lineStart = utf8.startIndex
        for _ in 1..<line {
            guard let newline = utf8[lineStart...].firstIndex(of: 10) else {
                return NSRange(location: source.utf16.count, length: 1)
            }
            lineStart = utf8.index(after: newline)
        }
        return diagnosticRange(source[lineStart...], offset: lineStart.utf16Offset(in: source), column: column)
    }
    package static func diagnosticRanges(_ source: String, locations: [(line: Int, column: Int)]) -> [NSRange] {
        if locations.count <= 1 { return locations.map { range(source, line: $0.line, column: $0.column) } }
        let utf8 = source.utf8
        let textLength = source.utf16.count
        var lineStarts = [(index: utf8.startIndex, offset: 0)]
        var reachedEnd = false
        return locations.map { location in
            guard location.line > 0 else { return NSRange(location: 0, length: 0) }
            while lineStarts.count < location.line && !reachedEnd {
                guard let last = lineStarts.last, let newline = utf8[last.index...].firstIndex(of: 10) else {
                    reachedEnd = true
                    break
                }
                let start = utf8.index(after: newline)
                lineStarts.append((start, last.offset + source[last.index..<start].utf16.count))
            }
            guard location.line <= lineStarts.count else { return NSRange(location: textLength, length: 1) }
            let start = lineStarts[location.line - 1]
            return diagnosticRange(source[start.index...], offset: start.offset, column: location.column)
        }
    }
    private static func diagnosticRange(_ suffix: Substring, offset startOffset: Int, column: Int) -> NSRange {
        var offset = startOffset
        var start = suffix.startIndex
        var currentColumn = 1
        while start < suffix.endIndex {
            let character = suffix[start]
            if currentColumn >= column || character == "\n" || character == "\r\n" { break }
            offset += character.utf16.count
            currentColumn += Lexer.columnCharacters(character).count
            suffix.formIndex(after: &start)
        }
        guard start < suffix.endIndex, suffix[start] != "\n", suffix[start] != "\r\n" else {
            return NSRange(location: offset, length: 1)
        }
        let character = suffix[start]
        let length = Lexer.isIdentifierPart(character)
            ? suffix[start...].prefix(while: Lexer.isIdentifierPart).utf16.count
            : character.utf16.count
        return NSRange(location: offset, length: length)
    }
}

// Syntax.swift
enum Characters {
        static func delimiterPieces(_ character: Character) -> [Character]? {
            let scalars = character.unicodeScalars
            guard scalars.count > 1, let first = scalars.first, first == "\"" || first == ")" else { return nil }
            return [Character(first)] + Array(String(String.UnicodeScalarView(scalars.dropFirst())))
        }
}
enum Lexer {
    static func columnCharacters(_ character: Character) -> [Character] {
        Characters.delimiterPieces(character) ?? [character]
    }
    static func isIdentifierPart(_ character: Character) -> Bool {
        guard let byte = character.asciiValue else { return character.isLetter || character.isNumber }
        return isIdentifierPart(byte)
    }
    private static func isIdentifierPart(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "@")...UInt8(ascii: "Z"), UInt8(ascii: "_"), UInt8(ascii: "a")...UInt8(ascii: "z"): return true
        default: return false
        }
    }
}

// Completion.swift
public enum LoomCompletion {
    package static func imports(_ library: String, in source: String) -> Bool { source.contains("import \(library)") }

    public static func isInString(_ source: String, at cursor: Int) -> Bool {
        cursorContext(source, max(0, min(cursor, source.utf16.count))) == .string
    }
    private enum ScanRegion {
        case code
        case interpolation(Int)
        case quotedString
        case rawString
        case lineComment
        case blockComment

        var endsAtLineBreak: Bool {
            switch self {
            case .rawString, .blockComment: return false
            case .code, .interpolation, .quotedString, .lineComment: return true
            }
        }
    }
    private enum CursorContext {
        case code
        case string
        case comment
    }
    private static func cursorContext(_ source: String, _ cursor: Int) -> CursorContext {
        var source = source
        source.makeContiguousUTF8()
        let limit = source.utf8.distance(from: source.startIndex, to: String.Index(utf16Offset: cursor, in: source))
        let bytes = Array(source.utf8.prefix(limit))
        var stack: [ScanRegion] = [.code]
        var i = 0
        while i < limit {
            let c = bytes[i]
            switch c {
            case 10, 34, 40, 41, 42, 47, 92: break
            default:
                i += 1
                continue
            }
            let next = i + 1 < limit ? bytes[i + 1] : 0
            if c == 10, stack[stack.count - 1].endsAtLineBreak {
                stack = [.code]
                i += 1
                continue
            }
            switch stack[stack.count - 1] {
            case .code, .interpolation:
                if c == 47 && next == 47 {
                    stack.append(.lineComment)
                    i += 2
                    continue
                }
                if c == 47 && next == 42 {
                    stack.append(.blockComment)
                    i += 2
                    continue
                }
                if c == 34 {
                    if i + 2 < limit && next == 34 && bytes[i + 2] == 34 {
                        stack.append(.rawString)
                        i += 3
                        continue
                    }
                    stack.append(.quotedString)
                } else if case let .interpolation(depth) = stack[stack.count - 1], c == 40 || c == 41 {
                    if c == 40 || depth > 1 {
                        stack[stack.count - 1] = .interpolation(c == 40 ? depth + 1 : depth - 1)
                    } else {
                        stack.removeLast()
                    }
                }
            case .quotedString:
                if c == 92 {
                    if i + 1 < limit {
                        if next == 40 { stack.append(.interpolation(1)) }
                        i += next == 10 ? 1 : 2
                        continue
                    }
                } else if c == 34 {
                    stack.removeLast()
                }
            case .rawString:
                if c == 34 && i + 2 < limit && next == 34 && bytes[i + 2] == 34 {
                    stack.removeLast()
                    i += 3
                    continue
                }
            case .lineComment:
                break
            case .blockComment:
                if c == 42 && next == 47 {
                    stack.removeLast()
                    i += 2
                    continue
                }
            }
            i += 1
        }
        switch stack[stack.count - 1] {
        case .quotedString, .rawString: return .string
        case .lineComment, .blockComment: return .comment
        case .code, .interpolation: return .code
        }
    }
}

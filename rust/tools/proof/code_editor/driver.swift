// The Swift side of the code editor comparison: it runs the real CodeBuffer, CodeTyping, CodeMarks and CodeMatches
// files on the scripts that code_editor.py writes, and prints what the editor holds after every step.
import Foundation
import LoomCompiler

public struct LoomCodeDiagnostic: Equatable {
    public let line: Int
    public let column: Int
    public let message: String
    public let isError: Bool

    public init(line: Int, column: Int, message: String, isError: Bool = true) {
        self.line = line
        self.column = column
        self.message = message
        self.isError = isError
    }
}

func hex(_ text: String) -> String { text.isEmpty ? "-" : text.utf8.map { String(format: "%02x", $0) }.joined() }

func unhex(_ text: String) -> String {
    guard text != "-" else { return "" }
    var bytes: [UInt8] = []
    var index = text.startIndex
    while index < text.endIndex {
        let next = text.index(index, offsetBy: 2)
        bytes.append(UInt8(text[index..<next], radix: 16) ?? 0)
        index = next
    }
    return String(decoding: bytes, as: UTF8.self)
}

func pair(_ range: NSRange) -> String { "\(range.location),\(range.length)" }

func syntax(_ name: String) -> CodeTyping.Syntax {
    switch name {
    case "json": return .json
    case "plain": return .plain
    default: return .loom
    }
}

func move(_ name: String) -> CodeBuffer.Move {
    switch name {
    case "left": return .left
    case "right": return .right
    case "wordLeft": return .wordLeft
    case "wordRight": return .wordRight
    case "lineStart": return .lineStart
    case "lineEnd": return .lineEnd
    case "start": return .start
    default: return .end
    }
}

var code = CodeBuffer()
var matches = CodeMatches("", in: code)
var query = ""

func fraction(_ per: String) -> Int { (Int(per) ?? 0) * code.length / 1000 }

func range(_ per: String, _ length: String) -> NSRange {
    let location = fraction(per)
    return NSRange(location: location, length: min(Int(length) ?? 0, code.length - location))
}

func state() -> String {
    let change = code.takeChange()
    if let change { matches.replace(change, in: code) }
    let typing = CodeTyping(code.text, syntax: code.syntax)
    let brackets = code.matchingBrackets(ignoring: { _ in false }).map { "\($0.0),\($0.1)" } ?? "-"
    let pairAround = typing.emptyPair(around: code.head).map(pair) ?? "-"
    let characters = code.selectedCharacters
    let whole = CodeMatches(query, in: code)
    let at = code.head
    return [
        "text=\(hex(code.text))", "sel=\(pair(code.selection))", "head=\(code.head)", "undo=\(code.canUndo ? 1 : 0)", "redo=\(code.canRedo ? 1 : 0)",
        "chars=\(characters.lowerBound)-\(characters.upperBound)", "change=\(change.map { "\($0.location),\($0.removed),\($0.inserted)" } ?? "-")",
        "lines=\(code.lines.starts.map(String.init).joined(separator: ","))", "mi=\(matches.ranges.map(pair).joined(separator: ";"))",
        "mw=\(whole.ranges.map(pair).joined(separator: ";"))", "selected=\(hex(code.selectedText))", "brackets=\(brackets)", "pair=\(pairAround)",
        "u1=\(pair(code.unit(clicks: 1, at: at)))", "u2=\(pair(code.unit(clicks: 2, at: at)))", "u3=\(pair(code.unit(clicks: 3, at: at)))",
    ].joined(separator: " ")
}

func run(_ parts: [String]) -> String {
    switch parts[0] {
    case "S":
        code = CodeBuffer(unhex(parts[2]), syntax: syntax(parts[1]))
        query = unhex(parts[3])
        matches = CodeMatches(query, in: code)
    case "sel": code.select(range(parts[1], parts[2]))
    case "type": code.type(unhex(parts[1]))
    case "nl": code.newline()
    case "indent": code.indent()
    case "ins": code.insert(unhex(parts[1]), replacing: range(parts[2], parts[3]))
    case "insel": code.insert(unhex(parts[1]))
    case "del": code.delete(move(parts[1]))
    case "mov": code.move(move(parts[1]), extending: parts[2] == "1")
    case "head": code.moveHead(to: fraction(parts[1]), extending: parts[2] == "1")
    case "cmt": code.toggleComment()
    case "snip": code.insertSnippet(unhex(parts[1]))
    case "imp": code.importLibrary(unhex(parts[1]))
    case "undo": code.undo()
    case "redo": code.redo()
    case "reset":
        code.reset(unhex(parts[1]))
        matches = CodeMatches(query, in: code)
    default: break
    }
    return state()
}

func pure(_ parts: [String]) -> String {
    switch parts[1] {
    case "caret": return CodeTyping.caret(inInserted: unhex(parts[2])).map(String.init) ?? "-"
    case "lines": return CodeLineChanges.lines(from: unhex(parts[2]), to: unhex(parts[3])).sorted().map(String.init).joined(separator: ",")
    case "json":
        let items = (parts[4] == "-" ? [] : parts[4].split(separator: ",")).map { LoomCompletionItem(label: unhex(String($0))) }
        let result = CodeJSONCompletion.complete(unhex(parts[2]), cursor: Int(parts[3]) ?? 0, items: items)
        return "\(pair(result.range)) \(result.items.map { hex($0.label) }.joined(separator: ","))"
    case "diag":
        var diagnostics: [LoomCodeDiagnostic] = []
        var index = 3
        while index + 2 < parts.count {
            diagnostics.append(LoomCodeDiagnostic(line: Int(parts[index]) ?? 0, column: Int(parts[index + 1]) ?? 0, message: "m", isError: parts[index + 2] == "1"))
            index += 3
        }
        let marks = CodeDiagnosticMarks(diagnostics, in: unhex(parts[2]))
        let lines = marks.lines.sorted { $0.key < $1.key }.map { "\($0.key):\($0.value ? 1 : 0)" }.joined(separator: ",")
        return marks.marks.map { "\($0.line),\($0.column),\(pair($0.range))" }.joined(separator: ";") + " \(lines) \(marks.errorLine.map(String.init) ?? "-")"
    default: return "?"
    }
}

setvbuf(stdout, nil, _IOLBF, 0)
while let line = readLine() {
    let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
    guard let first = parts.first else { continue }
    print(first == "P" ? pure(parts) : run(parts))
}

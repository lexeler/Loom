import Foundation

struct CodeUnits {
    private(set) var units: [UInt16]
    private var text: NSString

    init(_ text: String) { (units, self.text) = (Array(text.utf16), text as NSString) }

    mutating func replace(_ change: CodeChange, in text: String) {
        self.text = text as NSString
        let inserted = self.text.substring(with: NSRange(location: change.location, length: change.inserted))
        units.replaceSubrange(change.location..<change.location + change.removed, with: inserted.utf16)
    }

    func next(_ offset: Int) -> Int {
        let next = offset + 1
        if units[offset] < 0x300, next == units.count || units[next] < 0x300 { return next }
        return NSMaxRange(text.rangeOfComposedCharacterSequence(at: offset))
    }
}

struct CodeLayout {
    struct Row: Equatable {
        fileprivate(set) var line: Int
        fileprivate(set) var range: Range<Int>
        let isFirst: Bool
    }

    static let rowHeight: CGFloat = 19
    static let tabWidth = 4

    let advance: CGFloat
    private(set) var rows: [Row] = []
    private var text: CodeUnits
    private var firstRows: [Int] = []
    private let columns: Int

    var height: CGFloat { CGFloat(rows.count) * Self.rowHeight }

    init(_ buffer: CodeBuffer, width: CGFloat, advance: CGFloat) {
        (text, self.advance) = (CodeUnits(buffer.text), advance)
        columns = max(8, advance > 0 ? Int(min(CGFloat(1 << 20), width / advance)) : 1 << 20)
        place(0..<buffer.lines.lineCount, of: buffer, over: 0..<0, moving: 0)
    }

    mutating func replace(_ change: CodeChange, in buffer: CodeBuffer) {
        text.replace(change, in: buffer.text)
        let first = buffer.lines.line(forOffset: change.location) - 1, end = buffer.lines.line(forOffset: change.location + change.inserted)
        place(first..<end, of: buffer, over: first..<firstRows.count - (buffer.lines.lineCount - end), moving: change.inserted - change.removed)
    }

    private mutating func place(_ lines: Range<Int>, of buffer: CodeBuffer, over old: Range<Int>, moving delta: Int) {
        let first = old.lowerBound < firstRows.count ? firstRows[old.lowerBound] : rows.count
        let end = old.upperBound < firstRows.count ? firstRows[old.upperBound] : rows.count
        var added: [Row] = [], starts: [Int] = []
        starts.reserveCapacity(lines.count)
        for line in lines {
            let content = buffer.content(ofLineAt: buffer.lines.offset(forLine: line + 1))
            starts.append(first + added.count)
            var start = content.lowerBound
            repeat {
                let end = Self.end(of: text, from: start, to: content.upperBound, columns: columns)
                added.append(Row(line: line + 1, range: start..<end, isFirst: start == content.lowerBound))
                start = end
            } while start < content.upperBound
        }
        rows.replaceSubrange(first..<end, with: added)
        firstRows.replaceSubrange(old, with: starts)
        let movedRows = added.count - (end - first), movedLines = lines.count - old.count
        if movedRows != 0 { for line in lines.upperBound..<firstRows.count { firstRows[line] += movedRows } }
        guard delta != 0 || movedLines != 0 else { return }
        for row in (first + added.count)..<rows.count {
            rows[row].line += movedLines
            rows[row].range = rows[row].range.lowerBound + delta..<rows[row].range.upperBound + delta
        }
    }

    func row(at offset: Int, line: Int) -> Int {
        var row = firstRows[min(max(1, line), firstRows.count) - 1]
        while row + 1 < rows.count, !rows[row + 1].isFirst, rows[row + 1].range.lowerBound <= offset { row += 1 }
        return row
    }

    func x(of offset: Int, in row: Int) -> CGFloat {
        let range = rows[row].range
        return CGFloat(Self.columns(of: text, range.lowerBound..<min(max(offset, range.lowerBound), range.upperBound))) * advance
    }

    func caret(at offset: Int, line: Int) -> CGRect {
        let row = row(at: offset, line: line)
        return CGRect(x: x(of: offset, in: row), y: CGFloat(row) * Self.rowHeight, width: 1, height: Self.rowHeight)
    }

    func offset(at point: CGPoint) -> Int {
        let row = min(max(0, Int((point.y / Self.rowHeight).rounded(.down))), rows.count - 1)
        return offset(inRow: row, x: point.x)
    }

    func offset(inRow row: Int, x: CGFloat) -> Int {
        let range = rows[row].range, isWrapped = row + 1 < rows.count && !rows[row + 1].isFirst
        var column = 0, last = range.lowerBound, offset = range.lowerBound
        while offset < range.upperBound {
            let next = text.next(offset), width = Self.width(of: text, at: offset, column: column)
            if x < (CGFloat(column) + CGFloat(width) / 2) * advance { return offset }
            (last, offset, column) = (offset, next, column + width)
        }
        return isWrapped ? last : range.upperBound
    }

    func character(at point: CGPoint) -> Int? {
        guard point.x >= 0, point.y >= 0, point.y < height else { return nil }
        let range = rows[Int(point.y / Self.rowHeight)].range
        var column = 0, offset = range.lowerBound
        while offset < range.upperBound {
            column += Self.width(of: text, at: offset, column: column)
            if point.x < CGFloat(column) * advance { return offset }
            offset = text.next(offset)
        }
        return nil
    }

    func pieces(ofRow row: Int) -> [(range: Range<Int>, x: CGFloat)] {
        let range = rows[row].range
        var pieces: [(range: Range<Int>, x: CGFloat)] = []
        var column = 0, offset = range.lowerBound, start: (offset: Int, column: Int)?
        func close() {
            if let start { pieces.append((start.offset..<offset, CGFloat(start.column) * advance)) }
            start = nil
        }
        while offset < range.upperBound {
            let next = text.next(offset), width = Self.width(of: text, at: offset, column: column), unit = text.units[offset]
            if unit == 9 || (unit == 32 && start == nil) {
                close()
            } else if width > 1 {
                close()
                pieces.append((offset..<next, CGFloat(column) * advance))
            } else if start == nil {
                start = (offset, column)
            }
            (offset, column) = (next, column + width)
        }
        close()
        return pieces
    }

    func frames(of range: NSRange, from first: Int, to last: Int, spansBreaks: Bool = true) -> [CGRect] {
        guard range.length > 0, first <= last else { return [] }
        return (max(0, first)...min(last, rows.count - 1)).compactMap { row in
            let own = rows[row].range, start = max(range.location, own.lowerBound), end = min(NSMaxRange(range), own.upperBound)
            let breaks = spansBreaks && NSMaxRange(range) > own.upperBound && range.location <= own.upperBound && (row + 1 == rows.count || rows[row + 1].isFirst)
            guard start < end || breaks && start <= own.upperBound else { return nil }
            let left = x(of: start, in: row)
            return CGRect(x: left, y: CGFloat(row) * Self.rowHeight, width: x(of: end, in: row) - left + (breaks ? advance / 2 : 0), height: Self.rowHeight)
        }
    }

    func string(_ range: Range<Int>) -> String { String(decoding: text.units[range], as: UTF16.self) }

    static func columns(of text: CodeUnits, _ range: Range<Int>) -> Int {
        var column = 0, offset = range.lowerBound
        while offset < range.upperBound {
            column += width(of: text, at: offset, column: column)
            offset = text.next(offset)
        }
        return column
    }

    private static func width(of text: CodeUnits, at offset: Int, column: Int) -> Int {
        let unit = text.units[offset]
        if unit == 9 { return tabWidth - column % tabWidth }
        return unit < 0x1100 ? 1 : isWide(text, at: offset) ? 2 : 1
    }

    private static func isWide(_ text: CodeUnits, at offset: Int) -> Bool {
        guard let scalar = String(decoding: text.units[offset..<text.next(offset)], as: UTF16.self).unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE6F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x20000...0x3FFFD: return true
        default: return scalar.properties.isEmojiPresentation
        }
    }

    private static func end(of text: CodeUnits, from start: Int, to limit: Int, columns: Int) -> Int {
        var column = 0, offset = start, word: Int?
        while offset < limit {
            let width = width(of: text, at: offset, column: column), unit = text.units[offset]
            if column + width > columns, unit != 32, offset > start { return word ?? offset }
            column += width
            offset = text.next(offset)
            if unit == 32 || unit == 9 { word = offset }
        }
        return limit
    }
}

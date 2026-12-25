public struct LoomFieldTextRuns: Equatable, Sendable {
    public struct Run: Equatable, Sendable {
        public let line: Int
        public let joinsPrevious: Bool
        public fileprivate(set) var isBackwards: Bool
        public fileprivate(set) var bytes: Range<Int>
        public fileprivate(set) var characters: [UInt8] = []
        public fileprivate(set) var words: [UInt8] = []
        public fileprivate(set) var endsWithBreak = false
        fileprivate let offset: Int
        fileprivate var units: [UInt8] = []

        fileprivate func offset(before character: Int) -> Int { units.prefix(max(0, character)).reduce(offset) { $0 + Int($1) } }

        fileprivate func holds(_ caret: Int) -> Bool {
            let end = offset(before: units.count)
            return offset <= caret && (caret < end || caret == end && !endsWithBreak)
        }
    }

    public struct Position: Equatable, Sendable {
        public let run: Int
        public let character: Int

        public init(run: Int, character: Int) {
            self.run = run
            self.character = character
        }
    }

    public static let longestRun = Int(UInt8.max)

    public let runs: [Run]

    public init(_ text: String, lineStarts: [Int], isBackwards: (_ line: Int, _ bytes: Range<Int>) -> Bool = { _, _ in false }) {
        var runs: [Run] = []
        var line = 0, byte = 0, offset = 0
        var opensLine = true, followsWord = false

        func open(backwards: Bool) {
            runs.append(Run(line: line, joinsPrevious: !opensLine, isBackwards: backwards, bytes: byte..<byte, offset: offset))
            opensLine = false
        }
        func reachLine() {
            while line + 1 < lineStarts.count, lineStarts[line + 1] <= byte {
                line += 1
                opensLine = true
            }
        }

        for index in text.indices {
            let character = text[index], isBreak = character == "\n" || character == "\r\n"
            reachLine()
            var backwards = runs.last?.isBackwards ?? false
            if !isBreak { backwards = isBackwards(line, byte..<byte + character.utf8.count) }
            let isWord = LoomTextEdit.isWord(text, index), startsWord = isWord && !followsWord
            followsWord = isWord
            for (piece, size) in Self.pieces(character).enumerated() {
                if opensLine || runs.last?.isBackwards != backwards || runs.last?.characters.count == Self.longestRun { open(backwards: backwards) }
                let last = runs.count - 1
                if startsWord, piece == 0 { runs[last].words.append(UInt8(runs[last].characters.count)) }
                runs[last].characters.append(UInt8(size.bytes))
                runs[last].units.append(UInt8(size.units))
                byte += size.bytes
                offset += size.units
                runs[last].bytes = runs[last].bytes.lowerBound..<byte
                runs[last].endsWithBreak = isBreak
            }
            if isBreak { opensLine = true }
        }
        reachLine()
        if opensLine { open(backwards: false) }
        self.runs = runs
    }

    private static func pieces(_ character: Character) -> [(bytes: Int, units: Int)] {
        let whole = (bytes: character.utf8.count, units: character.utf16.count)
        guard whole.bytes > longestRun else { return [whole] }
        var pieces: [(bytes: Int, units: Int)] = [(0, 0)]
        for scalar in character.unicodeScalars {
            let bytes = UTF8.width(scalar), last = pieces.count - 1
            if pieces[last].bytes + bytes > longestRun {
                pieces.append((bytes, UTF16.width(scalar)))
            } else {
                pieces[last] = (pieces[last].bytes + bytes, pieces[last].units + UTF16.width(scalar))
            }
        }
        return pieces
    }

    public func position(of offset: Int, line: Int? = nil) -> Position {
        let index = runs.lastIndex { $0.line == line && $0.holds(offset) } ?? runs.lastIndex { $0.offset <= offset } ?? 0
        var end = runs[index].offset
        let character = runs[index].units.prefix { unit in
            end += Int(unit)
            return end <= offset
        }.count
        return Position(run: index, character: character)
    }

    public func offsets(in run: Int) -> [Int] {
        guard runs.indices.contains(run) else { return [] }
        return runs[run].units.reduce(into: [runs[run].offset]) { $0.append($0[$0.count - 1] + Int($1)) }
    }

    public func offset(of position: Position) -> (offset: Int, line: Int)? {
        guard runs.indices.contains(position.run) else { return nil }
        let run = runs[position.run]
        return (run.offset(before: position.character), run.line)
    }
}

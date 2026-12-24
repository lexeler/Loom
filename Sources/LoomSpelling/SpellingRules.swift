struct SpellingRules: Sendable {
    struct Replacement: Sendable {
        let from: [UInt16]
        let to: [UInt16]
        var atStart = false
        var atEnd = false
    }

    struct Seam: Sendable {
        let end: [UInt16]
        let endFlag: UInt16
        let start: [UInt16]
        let startFlag: UInt16
        let isPlainStem: Bool
        let joined: [UInt16]
    }

    struct Step: Sendable {
        let flag: UInt16
        let isOptional: Bool
        let repeats: Bool
    }

    struct Break: Sendable {
        let letters: [UInt16]
        let place: Place
        enum Place { case start, middle, end }
    }

    static let largestTable = 65_536
    static let largestList = 1_024
    static let longestLine = 512
    static let largestAffixes = 400_000
    private static let mostFields = 5

    var encoding = SpellingEncoding.latin
    var sets = SpellingFlagSets()
    var letters = SpellingLetters.usual
    var prefixes = SpellingAffixTree()
    var suffixes = SpellingAffixTree()

    var ignored = SpellingIgnored()
    var input = SpellingConversion()
    var output = SpellingConversion()
    var replacements = SpellingReplacements()
    var related = SpellingRelations()
    var tried: [UInt16] = []
    var keys: [UInt16] = []
    var breaks: [Break] = [Break(letters: [0x2D], place: .middle), Break(letters: [0x2D], place: .start), Break(letters: [0x2D], place: .end)]

    var forbidden: UInt16 = 0
    var noSuggest: UInt16 = 0
    var substandard: UInt16 = 0
    var warned: UInt16 = 0
    var forbidsWarned = false
    var needsAffix: UInt16 = 0
    var keepsCase: UInt16 = 0
    var circumfix: UInt16 = 0
    var stripsFully = false
    var checksSharps = false
    var splits = true
    var similar = 4

    var compound: UInt16 = 0
    var compoundFirst: UInt16 = 0
    var compoundMiddle: UInt16 = 0
    var compoundLast: UInt16 = 0
    var onlyInCompound: UInt16 = 0
    var compoundPermit: UInt16 = 0
    var compoundForbid: UInt16 = 0
    var compoundRoot: UInt16 = 0
    var forcesCapital: UInt16 = 0
    var compoundLeast = 3
    var compoundWords = 0
    var syllables = 0
    var vowels: Set<UInt16> = []
    var forbidsRepeated = false
    var forbidsReplaceable = false
    var forbidsCapitals = false
    var forbidsTriple = false
    var simplifiesTriple = false
    var moreSuffixes = false
    var seams: [Seam] = []
    var patterns: [[Step]] = []

    var joins: Bool { compound != 0 || compoundFirst != 0 || compoundLast != 0 || !patterns.isEmpty }

    init?(_ bytes: [UInt8]) {
        guard Self.eachLine(bytes, { Self.isAffix(bytes, $0[0]) || readHead($0.map { bytes[$0] }) }) else { return nil }
        var seen: [String: Int] = [:], tables: [Table] = [], numbers: [[UInt8]: Int] = [:], last = 0, strip: [UInt16] = [], add: [UInt16] = []
        var starts = SpellingAffixList(), ends = SpellingAffixList()
        let isWhole = Self.eachLine(bytes) { ranges in
            if Self.isAffix(bytes, ranges[0]) {
                guard ranges.count >= 4 else { return true }
                let atEnd = bytes[ranges[0].lowerBound] == 0x53
                if tables.isEmpty || tables[last].atEnd != atEnd || !Self.isSame(bytes, ranges[1], tables[last].name) {
                    let name = Array(bytes[ranges[1]]), key = [bytes[ranges[0].lowerBound]] + name
                    last = numbers[key] ?? tables.count
                    if last == tables.count {
                        tables.append(Table(name: name, flag: sets.flag(name[...]), atEnd: atEnd))
                        numbers[key] = last
                    }
                }
                if tables[last].left == 0 {
                    (tables[last].left, tables[last].crosses) = (SpellingFlagSets.number(bytes[ranges[3]]) ?? 0, bytes[ranges[2].lowerBound] == 0x59)
                } else {
                    tables[last].left -= 1
                    guard starts.count + ends.count < Self.largestAffixes else { return false }
                    if atEnd { addAffix(bytes, ranges, tables[last], &strip, &add, to: &ends) } else { addAffix(bytes, ranges, tables[last], &strip, &add, to: &starts) }
                }
                return true
            }
            let fields = ranges.map { bytes[$0] }
            let name = String(decoding: fields[0], as: UTF8.self)
            guard seen[name, default: 0] < Self.largestTable else { return true }
            seen[name, default: 0] += 1
            take(name, fields, isFirst: seen[name] == 1)
            return true
        }
        guard isWhole else { return nil }
        var continued = Array(repeating: false, count: 1 << 16)
        for set in starts.sets.union(ends.sets) {
            for flag in sets.flags(set) { continued[Int(flag)] = true }
        }
        prefixes = SpellingAffixTree(starts, atEnd: false, continued: continued)
        suffixes = SpellingAffixTree(ends, atEnd: true, continued: continued)
        replacements.index()
        related.index()
    }

    private mutating func readHead(_ fields: [ArraySlice<UInt8>]) -> Bool {
        guard fields.count > 1 else { return true }
        switch String(decoding: fields[0], as: UTF8.self) {
        case "SET":
            guard let found = SpellingEncoding(String(decoding: fields[1], as: UTF8.self)) else { return false }
            encoding = found
        case "FLAG":
            switch String(decoding: fields[1], as: UTF8.self).lowercased() {
            case "long": sets.kind = .long
            case "num": sets.kind = .number
            case "utf-8": sets.kind = .letter
            default: break
            }
        case "LANG": letters = ["tr", "az", "crh"].contains(String(decoding: fields[1].prefix { $0 != 0x5F && $0 != 0x2D }, as: UTF8.self)) ? .turkic : .usual
        case "IGNORE": ignored = SpellingIgnored(encoding.letters(fields[1]))
        default: break
        }
        return true
    }

    private static func isAffix(_ bytes: [UInt8], _ name: Range<Int>) -> Bool {
        let at = name.lowerBound
        return name.count == 3 && (bytes[at] == 0x53 || bytes[at] == 0x50) && bytes[at + 1] == 0x46 && bytes[at + 2] == 0x58
    }

    private static func isSame(_ bytes: [UInt8], _ range: Range<Int>, _ name: [UInt8]) -> Bool {
        guard range.count == name.count else { return false }
        for offset in name.indices where bytes[range.lowerBound + offset] != name[offset] { return false }
        return true
    }

    private static func eachLine(_ bytes: [UInt8], _ read: ([Range<Int>]) -> Bool) -> Bool {
        var at = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0, fields: [Range<Int>] = []
        while at < bytes.count {
            fields.removeAll(keepingCapacity: true)
            while at < bytes.count, !isEnd(bytes[at]) {
                let start = at
                while at < bytes.count, bytes[at] > 0x20 || !isSpace(bytes[at]) && !isEnd(bytes[at]) { at += 1 }
                if at > start, fields.count < mostFields { fields.append(start ..< at) }
                while at < bytes.count, isSpace(bytes[at]) { at += 1 }
            }
            at += 1
            if let first = fields.first, bytes[first.lowerBound] != 0x23, !read(fields) { return false }
        }
        return true
    }

    private static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x09 }

    static func isEnd(_ byte: UInt8) -> Bool { byte == 0x0A || byte == 0x0D }

    func read<Bytes: RandomAccessCollection<UInt8>>(_ bytes: Bytes, _ range: Range<Int>, into word: inout [UInt16]) where Bytes.Index == Int {
        word.removeAll(keepingCapacity: true)
        encoding.append(bytes, range, to: &word)
        ignored.remove(from: &word)
    }

    private static func slash<Bytes: RandomAccessCollection<UInt8>>(_ bytes: Bytes, _ field: Range<Int>) -> Int? where Bytes.Index == Int {
        for at in field where bytes[at] == 0x2F && (at == field.lowerBound || bytes[at - 1] != 0x5C) { return at }
        return nil
    }

    private static func parts(_ field: ArraySlice<UInt8>) -> (ArraySlice<UInt8>, ArraySlice<UInt8>) {
        slash(field, field.indices).map { (field[..<$0], field[($0 + 1)...]) } ?? (field, [])
    }

    private mutating func addAffix(_ bytes: [UInt8], _ fields: [Range<Int>], _ table: Table, _ strip: inout [UInt16], _ add: inout [UInt16], to list: inout SpellingAffixList) {
        let slash = Self.slash(bytes, fields[3]), text = fields[3].lowerBound ..< (slash ?? fields[3].upperBound)
        read(bytes, Self.isZero(bytes, fields[2]) ? 0 ..< 0 : fields[2], into: &strip)
        read(bytes, Self.isZero(bytes, text) ? 0 ..< 0 : text, into: &add)
        guard add.count <= SpellingAffixTree.longest, strip.count <= SpellingAffixTree.longest else { return }
        let condition = fields.count > 4 && bytes[fields[4].lowerBound] != 0x23 ? bytes[fields[4]] : [], next = sets.set(bytes, slash.map { $0 + 1 ..< fields[3].upperBound } ?? 0 ..< 0)
        list.append(flag: table.flag, crosses: table.crosses, strip: strip, add: add, next: next, condition: condition, encoding)
    }

    private static func isZero(_ bytes: [UInt8], _ field: Range<Int>) -> Bool { field.count == 1 && bytes[field.lowerBound] == 0x30 }

    private struct Table {
        let name: [UInt8]
        let flag: UInt16
        let atEnd: Bool
        var left = 0
        var crosses = false
    }

    private mutating func take(_ name: String, _ fields: [ArraySlice<UInt8>], isFirst: Bool) {
        switch name {
        case "FULLSTRIP": stripsFully = true
        case "CHECKSHARPS": checksSharps = true
        case "NOSPLITSUGS": splits = false
        case "FORBIDWARN": forbidsWarned = true
        case "COMPOUNDMORESUFFIXES": moreSuffixes = true
        case "CHECKCOMPOUNDDUP": forbidsRepeated = true
        case "CHECKCOMPOUNDREP": forbidsReplaceable = true
        case "CHECKCOMPOUNDCASE": forbidsCapitals = true
        case "CHECKCOMPOUNDTRIPLE": forbidsTriple = true
        case "SIMPLIFIEDTRIPLE": simplifiesTriple = true
        default: break
        }
        guard fields.count > 1 else { return }
        let value = fields[1], flag = { [sets] in sets.flag(value) }
        switch name {
        case "AF": if !isFirst { sets.addAlias(value) }
        case "TRY": tried = Array(encoding.letters(value).prefix(Self.longestLine))
        case "KEY": keys = Array(encoding.letters(value).prefix(Self.longestLine))
        case "FORBIDDENWORD": forbidden = flag()
        case "NOSUGGEST": noSuggest = flag()
        case "SUBSTANDARD": substandard = flag()
        case "WARN": warned = flag()
        case "NEEDAFFIX", "PSEUDOROOT": needsAffix = flag()
        case "KEEPCASE": keepsCase = flag()
        case "CIRCUMFIX": circumfix = flag()
        case "COMPOUNDFLAG": compound = flag()
        case "COMPOUNDBEGIN", "COMPOUNDFIRST": compoundFirst = flag()
        case "COMPOUNDMIDDLE": compoundMiddle = flag()
        case "COMPOUNDEND", "COMPOUNDLAST": compoundLast = flag()
        case "ONLYINCOMPOUND": onlyInCompound = flag()
        case "COMPOUNDPERMITFLAG": compoundPermit = flag()
        case "COMPOUNDFORBIDFLAG": compoundForbid = flag()
        case "COMPOUNDROOT": compoundRoot = flag()
        case "FORCEUCASE": forcesCapital = flag()
        case "COMPOUNDMIN": compoundLeast = max(1, SpellingFlagSets.number(value) ?? 3)
        case "COMPOUNDWORDMAX": compoundWords = SpellingFlagSets.number(value) ?? 0
        case "MAXNGRAMSUGS": similar = min(20, SpellingFlagSets.number(value) ?? 4)
        case "COMPOUNDSYLLABLE":
            syllables = SpellingFlagSets.number(value) ?? 0
            if fields.count > 2 { vowels = Set(encoding.letters(fields[2])) }
        case "BREAK":
            if isFirst { breaks = [] } else if breaks.count < Self.largestList / 16 { addBreak(encoding.letters(value)) }
        case "MAP":
            if !isFirst, related.count < Self.largestList { related.append(Array(Self.groups(Array(encoding.letters(value).prefix(Self.longestLine))).prefix(64))) }
        case "REP":
            if !isFirst, fields.count > 2 { addReplacement(encoding.letters(value), encoding.letters(fields[2])) }
        case "ICONV":
            if !isFirst, fields.count > 2 { input.append(conversion(value, fields[2])) }
        case "OCONV":
            if !isFirst, fields.count > 2 { output.append(conversion(value, fields[2])) }
        case "COMPOUNDRULE":
            if !isFirst, patterns.count < Self.largestList { patterns.append(steps(value)) }
        case "CHECKCOMPOUNDPATTERN":
            if !isFirst, fields.count > 2, seams.count < Self.largestList { addSeam(fields) }
        default: break
        }
    }

    private mutating func addBreak(_ letters: [UInt16]) {
        if letters.count > 1, letters[0] == 0x5E {
            breaks.append(Break(letters: Array(letters.dropFirst()), place: .start))
        } else if letters.count > 1, letters[letters.count - 1] == 0x24 {
            breaks.append(Break(letters: Array(letters.dropLast()), place: .end))
        } else {
            breaks.append(Break(letters: letters, place: .middle))
        }
    }

    mutating func addReplacement(_ from: [UInt16], _ to: [UInt16]) {
        let atStart = from.count > 1 && from.first == 0x5E, atEnd = from.count > 1 && from.last == 0x24
        let from = Array(from.dropFirst(atStart ? 1 : 0).dropLast(atEnd ? 1 : 0))
        guard !from.isEmpty, from.count <= SpellingAffixTree.longest, to.count <= SpellingAffixTree.longest else { return }
        replacements.append(Replacement(from: from, to: to.map { $0 == 0x5F ? 0x20 : $0 }, atStart: atStart, atEnd: atEnd))
    }

    private func conversion(_ from: ArraySlice<UInt8>, _ to: ArraySlice<UInt8>) -> Replacement {
        var from = encoding.letters(from)
        let atStart = from.count > 1 && from.first == 0x5F, atEnd = from.count > 1 && from.last == 0x5F
        from = Array(from.dropFirst(atStart ? 1 : 0).dropLast(atEnd ? 1 : 0))
        return Replacement(from: from, to: to.elementsEqual([0x30]) ? [] : encoding.letters(to).map { $0 == 0x5F ? 0x20 : $0 }, atStart: atStart, atEnd: atEnd)
    }

    private static func groups(_ letters: [UInt16]) -> [[UInt16]] {
        var result: [[UInt16]] = [], at = 0
        while at < letters.count {
            if letters[at] == 0x28, let end = letters[at...].firstIndex(of: 0x29) {
                result.append(Array(letters[(at + 1) ..< end]))
                at = end + 1
            } else {
                result.append([letters[at]])
                at += 1
            }
        }
        return result.filter { !$0.isEmpty }
    }

    private func steps(_ bytes: ArraySlice<UInt8>) -> [Step] {
        let units = sets.kind == .letter ? SpellingEncoding.utf8.letters(bytes) : bytes.map(UInt16.init)
        var flags: [(UInt16, UInt16)] = [], at = 0
        while at < units.count, flags.count < 32 {
            if units[at] == 0x28, let end = units[at...].firstIndex(of: 0x29) {
                let inner = units[(at + 1) ..< end]
                flags.append((sets.kind == .letter ? inner.first ?? 0 : sets.flag(ArraySlice(inner.map { UInt8(truncatingIfNeeded: $0) })), 0))
                at = end + 1
            } else if units[at] == 0x2A || units[at] == 0x3F, let last = flags.indices.last {
                flags[last].1 = units[at]
                at += 1
            } else {
                flags.append((units[at], 0))
                at += 1
            }
        }
        return flags.map { Step(flag: $0.0, isOptional: $0.1 != 0, repeats: $0.1 == 0x2A) }
    }

    private mutating func addSeam(_ fields: [ArraySlice<UInt8>]) {
        let (end, endFlag) = Self.parts(fields[1]), (start, startFlag) = Self.parts(fields[2])
        let isPlainStem = end.elementsEqual([0x30])
        let joined = fields.count > 3 && fields[3].first != 0x23 ? encoding.letters(fields[3]) : []
        seams.append(Seam(end: isPlainStem ? [] : encoding.letters(end), endFlag: endFlag.isEmpty ? 0 : sets.flag(endFlag),
                          start: encoding.letters(start), startFlag: startFlag.isEmpty ? 0 : sets.flag(startFlag), isPlainStem: isPlainStem, joined: joined))
    }
}

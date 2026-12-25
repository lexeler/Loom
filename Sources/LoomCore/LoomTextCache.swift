struct LoomSearch {
    private static let predicate: [Instr] = [
        .local(1), .push(.string("")), .binary(.eq), .shortCircuit(.or, 8),
        .local(0), .call(.lower, 1), .local(1), .call(.contains, 2)
    ]
    private static let filterLimit = 4
    private var filters: [Int: Filter] = [:]

    mutating func eval(_ index: Int, slots: [Value], locals: ValueBuffer, program: [Expr], work: inout Int) -> Value? {
        let code = program[index].code
        guard code.count == 2, case let .slot(slot) = code[0], case let .each(.filter, body, base) = code[1],
              slots.indices.contains(Int(slot)), case let .list(items) = slots[Int(slot)] else { return nil }
        let filter: Filter
        if let cached = filters[index] {
            filter = cached
        } else {
            guard program.indices.contains(Int(body)),
                  let compiled = Filter(program[Int(body)].code, item: Int32(base), program: program) else { return nil }
            if filters.count >= Self.filterLimit { filters.removeAll(keepingCapacity: true) }
            filters[index] = compiled
            filter = compiled
        }
        var steps = code.count
        guard case let .string(query) = filter.query.value(slots, locals, &steps),
              let hits = filter.run(items, query, &steps) else { return nil }
        work += steps
        return hits
    }

    private final class Filter {
        enum Kind {
            case helper
            case inline(lowercased: Bool)
        }

        let kind: Kind
        let query: Operand
        let fields: [LoomFieldSite]

        init?(_ code: [Instr], item: Int32, program: [Expr]) {
            if let helper = Self.parseHelper(code, item: item, program: program) {
                self.kind = .helper
                self.query = helper.query
                self.fields = helper.fields
                return
            }
            if let inline = Self.parseInline(code, item: item) {
                self.kind = .inline(lowercased: inline.lowercased)
                self.query = inline.query
                self.fields = inline.fields
                return
            }
            return nil
        }

        private static func parseHelper(_ code: [Instr], item: Int32, program: [Expr]) -> (query: Operand, fields: [LoomFieldSite])? {
            guard code.count == 4 || code.count == 9,
                  case .local(item) = code[0], case let .field(first) = code[1],
                  let query = Operand(code[2]), query.isLoopInvariant(before: Int(item)),
                  case let .apply(fn, 2) = code[3], program.indices.contains(Int(fn)),
                  program[Int(fn)].code == LoomSearch.predicate else { return nil }
            if case .constant = query { return nil }
            if code.count == 4 {
                return (query, [first])
            }
            guard case .shortCircuit(.or, 9) = code[4], case .local(item) = code[5],
                  case let .field(second) = code[6], code[7] == code[2], code[8] == code[3] else { return nil }
            return (query, [first, second])
        }

        private static func parseInline(_ code: [Instr], item: Int32) -> (query: Operand, fields: [LoomFieldSite], lowercased: Bool)? {
            guard code.count == 8 || code.count == 9 else { return nil }
            let queryInstr: Instr
            if case .push(.string("")) = code[1], case .binary(.eq) = code[2] {
                queryInstr = code[0]
            } else if case .push(.string("")) = code[0], case .binary(.eq) = code[2] {
                queryInstr = code[1]
            } else {
                return nil
            }
            guard let query = Operand(queryInstr), query.isLoopInvariant(before: Int(item)) else { return nil }
            if case .constant = query { return nil }
            guard case let .shortCircuit(.or, target) = code[3], Int(target) == code.count,
                  case .local(item) = code[4], case let .field(field) = code[5] else { return nil }
            if code.count == 8 {
                guard code[6] == queryInstr, case .call(.contains, 2) = code[7] else { return nil }
                return (query, [field], false)
            }
            guard case .call(.lower, 1) = code[6], code[7] == queryInstr, case .call(.contains, 2) = code[8] else { return nil }
            return (query, [field], true)
        }

        private static let cellLimit = 8192
        private static let byteLimit = 1 << 20
        private static let fieldCallSteps = 4 + 1
        private static let emptyQuerySteps = 4
        private var cellSources: [String] = []
        private var cellLowers: [String] = []
        private var cellCosts: [Int] = []
        private var cellGens: [UInt64] = []
        private var allCellsPopulated = false
        private var totalCellCost = 0
        private var bytes = 0
        private var lastItems: [Value] = []
        private var generation: UInt64 = 0
        private var lastUniqueQuery = ""
        private var rawByteMisses: [UInt64] = []

        private func resetCells(count: Int) {
            cellSources = Array(repeating: "", count: count)
            cellLowers = Array(repeating: "", count: count)
            cellCosts = Array(repeating: 0, count: count)
            cellGens = Array(repeating: 0, count: count)
            bytes = 0
            allCellsPopulated = false
            totalCellCost = 0
        }

        private func prepareQuery(_ query: String, count: Int, sameSource: Bool) -> Bool {
            let unique = LoomText.hasOneSpelling(query.utf8)
            if !unique || !sameSource || !query.utf8.starts(with: lastUniqueQuery.utf8) {
                rawByteMisses = Array(repeating: 0, count: (count + 63) / 64)
            }
            lastUniqueQuery = unique ? query : ""
            return unique
        }

        private func containsAndRecordRawMiss(_ text: String, _ query: String, unique: Bool, asciiQuery: Bool, at index: Int, misses: inout [UInt64]) -> Bool {
            guard unique else { return LoomText.contains(text, query) }
            let word = index >> 6
            let bit = UInt64(1) << (index & 63)
            if misses[word] & bit != 0 { return false }
            if #available(macOS 26, *) {
                #if compiler(>=6.3)
                if asciiQuery {
                    let input = text.utf8Span
                    if input.isKnownASCII {
                        let found = LoomText.search(input.span, query.utf8Span.span)
                        if !found { misses[word] |= bit }
                        return found
                    }
                }
                #endif
                let bytes = text.utf8.span
                let needle = query.utf8.span
                guard let at = LoomText.find(bytes, needle) else {
                    misses[word] |= bit
                    return false
                }
                if LoomText.isBoundary(bytes, before: at),
                   LoomText.isBoundary(bytes, after: at + needle.count) { return true }
            } else {
                guard let at = LoomText.find(text.utf8, query.utf8) else {
                    misses[word] |= bit
                    return false
                }
                if LoomText.wholeMatch(in: text, at: at, length: query.utf8.count) { return true }
            }
            return LoomText.contains(text, query)
        }

        private static func isPlainASCIIQuery(_ query: String) -> Bool {
            if #available(macOS 26, *) {
                #if compiler(>=6.3)
                let q = query.utf8Span
                guard q.isKnownASCII else { return false }
                let span = q.span
                return span.count > 0 && span[0] != 10 && span[span.count - 1] != 13
                #else
                return false
                #endif
            }
            return false
        }

        private func cellValue(_ text: String, at index: Int, lowercased: Bool) -> (text: String, cost: Int, stored: Bool)? {
            if cellGens[index] != 0, LoomText.identical(cellSources[index], text) {
                cellGens[index] = generation
                return (cellLowers[index], cellCosts[index], true)
            }
            let folded: String
            let cost: Int
            if lowercased {
                guard case let .string(lower) = LoomText.lower(.string(text)) else { return nil }
                folded = lower
                cost = (text.utf8.count >> 5) + (lower.utf8.count >> 5)
            } else {
                folded = text
                cost = text.utf8.count >> 5
            }
            if cellGens[index] != 0 {
                bytes -= cellSources[index].utf8.count + cellLowers[index].utf8.count
            }
            let size = text.utf8.count + folded.utf8.count
            if bytes + size <= Self.byteLimit {
                cellSources[index] = text
                cellLowers[index] = folded
                cellCosts[index] = cost
                cellGens[index] = generation
                bytes += size
                return (folded, cost, true)
            } else {
                cellSources[index] = ""
                cellLowers[index] = ""
                cellCosts[index] = 0
                cellGens[index] = 0
                return (folded, cost, false)
            }
        }

        func run(_ items: [Value], _ query: String, _ steps: inout Int) -> Value? {
            guard items.count <= Self.cellLimit / fields.count else { return nil }
            switch kind {
            case .helper:
                return runHelper(items, query, &steps)
            case let .inline(lowercased):
                return runInline(items, query, lowercased: lowercased, &steps)
            }
        }

        private func runHelper(_ items: [Value], _ query: String, _ steps: inout Int) -> Value? {
            let rowSteps = 1 + (fields.count - 1)
            if query.isEmpty {
                for item in items {
                    guard case .record = item else { return nil }
                }
                steps += items.count * (rowSteps + Self.fieldCallSteps + Self.emptyQuerySteps)
                return .list(items)
            }
            let count = items.count * fields.count
            let sameSource = cellGens.count == count && generation != 0 && LazyEdit.sameListStorage(items, lastItems)
            if !sameSource {
                if cellGens.count != count { resetCells(count: count) }
                allCellsPopulated = false
                generation &+= 1
                if generation == 0 {
                    resetCells(count: count)
                    generation = 1
                }
                lastItems = items
            }
            let unique = prepareQuery(query, count: count, sameSource: sameSource)
            let asciiQuery = unique && Self.isPlainASCIIQuery(query)
            var misses: [UInt64] = []
            swap(&misses, &rawByteMisses)
            defer { swap(&misses, &rawByteMisses) }
            let queryCost = query.utf8.count >> 5
            let callCost = Self.fieldCallSteps + LoomSearch.predicate.count + 2 * queryCost
            var hits: [Value] = []
            for (row, item) in items.enumerated() {
                steps += rowSteps
                let base = row * fields.count
                for column in 0..<fields.count {
                    let idx = base + column
                    if sameSource, unique, misses[idx >> 6] & (UInt64(1) << (idx & 63)) != 0, cellGens[idx] == generation {
                        steps += callCost + cellCosts[idx]
                        guard steps <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                        continue
                    }
                    let folded: String
                    let cost: Int
                    if sameSource, cellGens[idx] == generation {
                        folded = cellLowers[idx]
                        cost = cellCosts[idx]
                    } else {
                        guard case let .record(record) = item,
                              case let .string(text) = fields[column].read(record),
                              let resolved = cellValue(text, at: idx, lowercased: true) else {
                            lastItems = []
                            return nil
                        }
                        folded = resolved.text
                        cost = resolved.cost
                    }
                    steps += callCost + cost
                    guard steps <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                    if containsAndRecordRawMiss(folded, query, unique: unique, asciiQuery: asciiQuery, at: idx, misses: &misses) {
                        hits.append(item)
                        break
                    }
                }
            }
            return .list(hits)
        }

        private func runInline(_ items: [Value], _ query: String, lowercased: Bool, _ steps: inout Int) -> Value? {
            if query.isEmpty {
                steps += items.count * (1 + Self.emptyQuerySteps)
                guard steps <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                return .list(items)
            }
            let count = items.count
            let sameSource = cellGens.count == count && generation != 0 && LazyEdit.sameListStorage(items, lastItems)
            if !sameSource {
                if cellGens.count != count { resetCells(count: count) }
                allCellsPopulated = false
                totalCellCost = 0
                generation &+= 1
                if generation == 0 {
                    resetCells(count: count)
                    generation = 1
                }
                lastItems = items
            }
            let unique = prepareQuery(query, count: count, sameSource: sameSource)
            let asciiQuery = unique && Self.isPlainASCIIQuery(query)
            var misses: [UInt64] = []
            swap(&misses, &rawByteMisses)
            defer { swap(&misses, &rawByteMisses) }
            let queryCost = query.utf8.count >> 5
            let bodySteps = lowercased ? 9 : 8
            let rowBaseSteps = 1 + bodySteps + 2 * queryCost
            var hits: [Value] = []
            if sameSource, allCellsPopulated, unique {
                let total = steps + count * rowBaseSteps + totalCellCost
                guard total <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                steps = total
                var lowers: [String] = []
                swap(&lowers, &cellLowers)
                defer { swap(&lowers, &cellLowers) }
                if #available(macOS 26, *) {
                    #if compiler(>=6.3)
                    if asciiQuery {
                        let needle = query.utf8Span.span
                        var word = 0
                        while word < misses.count {
                            let base = word << 6
                            let limit = min(64, count - base)
                            let validMask: UInt64 = limit == 64 ? ~UInt64(0) : (UInt64(1) << limit) - 1
                            var live = (~misses[word]) & validMask
                            var addedMisses: UInt64 = 0
                            while live != 0 {
                                let bit = live.trailingZeroBitCount
                                live &= live - 1
                                let row = base + bit
                                let input = lowers[row].utf8Span
                                let found: Bool
                                if input.isKnownASCII {
                                    found = LoomText.search(input.span, needle)
                                    if !found { addedMisses |= UInt64(1) << bit }
                                } else {
                                    let bytes = lowers[row].utf8.span
                                    if let at = LoomText.find(bytes, needle) {
                                        if LoomText.isBoundary(bytes, before: at),
                                           LoomText.isBoundary(bytes, after: at + needle.count) {
                                            found = true
                                        } else {
                                            found = LoomText.contains(lowers[row], query)
                                        }
                                    } else {
                                        addedMisses |= UInt64(1) << bit
                                        found = false
                                    }
                                }
                                if found { hits.append(items[row]) }
                            }
                            if addedMisses != 0 { misses[word] |= addedMisses }
                            word += 1
                        }
                        return .list(hits)
                    }
                    #endif
                }
                var word = 0
                while word < misses.count {
                    let base = word << 6
                    let limit = min(64, count - base)
                    let validMask: UInt64 = limit == 64 ? ~UInt64(0) : (UInt64(1) << limit) - 1
                    var live = (~misses[word]) & validMask
                    while live != 0 {
                        let bit = live.trailingZeroBitCount
                        live &= live - 1
                        let row = base + bit
                        if containsAndRecordRawMiss(lowers[row], query, unique: true, asciiQuery: asciiQuery, at: row, misses: &misses) {
                            hits.append(items[row])
                        }
                    }
                    word += 1
                }
                return .list(hits)
            }
            let field = fields[0]
            var populated = true
            var costSum = 0
            for (row, item) in items.enumerated() {
                if sameSource, unique, misses[row >> 6] & (UInt64(1) << (row & 63)) != 0, cellGens[row] == generation {
                    let cost = cellCosts[row]
                    steps += rowBaseSteps + cost
                    guard steps <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                    costSum += cost
                    continue
                }
                let text: String
                let cost: Int
                if sameSource, cellGens[row] == generation {
                    text = cellLowers[row]
                    cost = cellCosts[row]
                } else {
                    guard case let .record(record) = item,
                          case let .string(raw) = field.read(record),
                          let resolved = cellValue(raw, at: row, lowercased: lowercased) else {
                        lastItems = []
                        allCellsPopulated = false
                        return nil
                    }
                    text = resolved.text
                    cost = resolved.cost
                    if !resolved.stored { populated = false }
                }
                costSum += cost
                steps += rowBaseSteps + cost
                guard steps <= LoomRuntimeLimits.appExpressionSteps else { return nil }
                if containsAndRecordRawMiss(text, query, unique: unique, asciiQuery: asciiQuery, at: row, misses: &misses) {
                    hits.append(item)
                }
            }
            if populated {
                allCellsPopulated = true
                totalCellCost = costSum
            }
            return .list(hits)
        }
    }
}

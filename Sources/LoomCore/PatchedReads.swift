struct LoomNodeReads: Equatable {
    static let scopes: UInt64 = 1 << 63
    static let known: UInt64 = 1 << 62
    static let otherNames: UInt64 = 1 << 61
    static let everyName: UInt64 = known - 1

    var locals: UInt64 = 0
    var whole: UInt64 = 0
    var names: UInt64 = 0

    var hasScopes: Bool { names & LoomNodeReads.scopes != 0 }

    @inline(__always)
    static func bit(_ local: Int) -> UInt64 {
        local < 0 ? ~0 : 1 << UInt64(Swift.min(local, 63))
    }

    mutating func add(_ local: Int32) {
        let bit = LoomNodeReads.bit(Int(local))
        locals |= bit
        whole |= bit
    }

    mutating func add(_ local: Int32, name: UInt64) {
        locals |= LoomNodeReads.bit(Int(local))
        names |= name
    }

    mutating func addEverything() {
        locals = ~0
        whole = ~0
        names |= LoomNodeReads.everyName
    }

    mutating func formUnion(_ other: LoomNodeReads) {
        locals |= other.locals
        whole |= other.whole
        names |= other.names
    }
}

struct LoomPatchedReads {
    var whole: UInt64 = 0
    var locals: UInt64 = 0
    var names: UInt64 = 0

    @inline(__always)
    func touches(_ reads: LoomNodeReads) -> Bool {
        if reads.locals & whole | reads.whole & locals != 0 { return true }
        return reads.locals & locals != 0 && reads.names & names != 0
    }
}

final class LoomNodeReadTable {
    private let nodes: [Node]
    private let exprs: [Expr]
    private var table: [LoomNodeReads] = []
    private var nameBits: [String: UInt64] = [:]
    private var recent: [(names: [String], bits: UInt64)] = []
    private static let recentLimit = 4

    init(nodes: [Node], exprs: [Expr]) {
        self.nodes = nodes
        self.exprs = exprs
    }

    @inline(__always)
    func reads(_ node: Int32) -> LoomNodeReads {
        let n = Int(node)
        if n >= 0 && n < table.count {
            let known = table[n]
            if known.names & LoomNodeReads.known != 0 { return known }
        }
        return find(node)
    }

    private func name(_ name: String) -> UInt64 {
        if let known = nameBits[name] { return known }
        let bit: UInt64 = 1 << UInt64(nameBits.count)
        guard bit < LoomNodeReads.otherNames else { return LoomNodeReads.otherNames }
        nameBits[name] = bit
        return bit
    }

    func names(_ names: [String]) -> UInt64 {
        for known in recent where known.names == names { return known.bits }
        var bits: UInt64 = 0
        for name in names { bits |= self.name(name) }
        if recent.count == LoomNodeReadTable.recentLimit { recent.removeFirst() }
        recent.append((names, bits))
        return bits
    }

    private func find(_ id: Int32) -> LoomNodeReads {
        var reads = LoomNodeReads()
        guard id >= 0, Int(id) < nodes.count else {
            reads.addEverything()
            return reads
        }
        if table.isEmpty { table = [LoomNodeReads](repeating: reads, count: nodes.count) }
        let node = nodes[Int(id)]
        for prop in node.props {
            if case let .expr(x) = prop.value { scan(x, depth: 0, &reads) }
        }
        for child in node.children { reads.formUnion(self.reads(child)) }
        reads.names |= node.kind == .bind || node.kind == .forEach ? LoomNodeReads.known | LoomNodeReads.scopes : LoomNodeReads.known
        table[Int(id)] = reads
        return reads
    }

    private func scan(_ x: Int32, depth: Int, _ reads: inout LoomNodeReads) {
        guard depth < LoomReadFlow.depthLimit, x >= 0, Int(x) < exprs.count else {
            reads.addEverything()
            return
        }
        let code = exprs[Int(x)].code
        var targets: [Int32] = []
        for (n, instruction) in code.enumerated() {
            switch instruction {
            case let .local(local):
                if n + 1 < code.count, case let .field(site) = code[n + 1], !targets.contains(Int32(n + 1)) {
                    reads.add(local, name: name(site.name))
                } else {
                    reads.add(local)
                }
            case let .localField(local, site):
                reads.add(local, name: name(site.name))
            case let .localIndex(local, _):
                reads.add(local)
            case let .store(local):
                reads.add(Int32(local))
            case let .each(_, body, _):
                scan(body, depth: depth + 1, &reads)
            case let .jump(target), let .jumpIfFalse(target), let .shortCircuit(_, target):
                if Int(target) <= n { reads.addEverything() }
                targets.append(target)
            default:
                break
            }
        }
    }
}

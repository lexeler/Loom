import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class ReduceAppendTests: XCTestCase {
    private static let starts = ["[]", "[0]", "\"a\"", "1", "nil", "[\"k\": 1]"]
    private static let sources = ["range(n)", "mixed", "tags"]
    private static let direct = [
        "[x]", "x", "acc", "[acc]", "[x, i]", "[[\"id\": x, \"n\": i]]", "[count(acc)]", "[last(acc)]", "[acc[count(acc) - 1]]", "slice(acc, 0, 2)",
        "map(range(3), j => [x, j])", "reduce(range(i), [], (inner, j) => inner + [j, count(acc)])", "(x ?? [])", "pair(x, i)", "\"s\"", "1", "nil", "[nil, \"\\(x)\"]",
    ]
    private static let branched = ["(i % 2 == 0 ? [x] : [])", "(i > 3 && x ? x : [[x]])", "(x == 1 || x == [1] ? acc : [i])"]
    private static let other = ["acc + [x] + [i]", "count(acc) > 2 ? acc : acc + [x]", "[x] + acc", "[acc[0] + 1]"]

    private func document(_ bodies: [String], from starts: [String]) throws -> LoomRuntime {
        var handlers = ""
        for start in starts {
            for source in Self.sources {
                for body in bodies { handlers += "on e\(handlers.count)(n) { out = reduce(\(source), \(start), (acc, x, i) => \(body)) }\n" }
            }
        }
        let runtime = LoomRuntime(document: try LoomCompiler.compile("""
        state out = 0
        state mixed = [[1], 2, [[3], ["a": 4]], nil, [], "s", [5, 6], true, [7]]
        state tags = ["a": 1, "b": [2]]
        func pair(x, i) = [x, i]
        \(handlers)
        VStack { Text("reduce") }
        """), trust: .app)
        _ = runtime.flush()
        return runtime
    }

    private func roots(_ exprs: [Expr]) -> [Int] {
        exprs.indices.filter { index in
            guard case .each(.reduce, _, _)? = exprs[index].code.last else { return false }
            return exprs[index].lowestLocal == 0 || exprs[index].lowestLocal == .max
        }
    }

    private func outcome(_ exprs: [Expr], _ index: Int, _ slots: [Value], _ locals: [Value], from start: Int) -> [Value] {
        var steps = start
        let value = VM.run(exprs[index], slots, ValueBuffer(locals), nil, exprs, 0, &steps)
        return [value, .int(steps)]
    }

    private func unlinked(_ exprs: [Expr]) -> [Expr] { exprs.map { Expr(code: $0.code) } }

    func testEveryFormGivesTheValueAndTheStepsOfTheCopyingLoop() throws {
        let runtime = try document((Self.direct + Self.branched).map { "acc + \($0)" } + Self.other, from: Self.starts)
        let exprs = runtime.document.exprs
        let copying = unlinked(exprs)
        let plans = [(exprs, copying), (exprs.map { $0.fusing() }, copying.map { $0.fusing() })]
        var kernels = 0
        for index in roots(exprs) {
            for n in [0, 1, 7] {
                let locals = [Value.int(n)]
                for (plan, reference) in plans {
                    let expected = outcome(reference, index, runtime.slots, locals, from: 0)
                    XCTAssertEqual(outcome(plan, index, runtime.slots, locals, from: 0), expected, "expr \(index) n \(n)")
                    let needed = expected[1].asInt ?? 0
                    for left in stride(from: 0, to: needed, by: max(1, needed / 12)) {
                        let start = VM.stepLimit - left
                        XCTAssertEqual(outcome(plan, index, runtime.slots, locals, from: start), outcome(reference, index, runtime.slots, locals, from: start), "expr \(index) n \(n) left \(left)")
                    }
                }
                for speculate in [true, false] {
                    var steps = 0
                    guard let result = Kernel.build(index, exprs, speculate: speculate)?.run(runtime.slots, ValueBuffer(locals), nil, exprs, &steps) else { continue }
                    kernels += 1
                    XCTAssertEqual(result, outcome(copying, index, runtime.slots, locals, from: 0)[0], "kernel \(index) n \(n)")
                }
            }
        }
        XCTAssertGreaterThan(kernels, 1000)
    }

    func testOnlyBodiesThatAddToTheAccumulatorExtendIt() throws {
        for (bodies, extends) in [(["acc + [x]", "acc + x", "acc + pair(x, i)", "acc + [acc[count(acc) - 1]]", "acc + (i > 1 ? [x] : [])"], true), (Self.other, false)] {
            let exprs = try document(bodies, from: ["[]", "[0]"]).document.exprs
            for index in roots(exprs) {
                guard case let .each(_, body, _)? = exprs[index].code.last else { return XCTFail("expr \(index)") }
                let listing = try XCTUnwrap(VM.kernelListing(program: exprs, index: index, speculate: false))
                XCTAssertEqual(exprs[Int(body)].extendsLocal, extends, listing)
                XCTAssertEqual(listing.contains("extendV"), extends, listing)
            }
        }
    }

    func testTheListLimitsStayTheSame() throws {
        func nested(_ depth: Int) -> Value { (0..<depth).reduce(.int(1)) { value, _ in .list([value]) } }
        func zeros(_ count: Int) -> Value { .list([Value](repeating: .int(0), count: count)) }
        let block = zeros(100_000), large = Value.list([Value](repeating: block, count: 10))
        let cases: [(start: Value, items: [Value], fits: Bool)] = [
            (zeros(VM.collectionLimit - 2), [zeros(1), zeros(1)], true),
            (zeros(VM.collectionLimit - 2), [zeros(1), zeros(1), zeros(1)], false),
            (zeros(VM.collectionLimit - 2), [zeros(3), zeros(1)], false),
            (large, [.list([zeros(48_553)]), .list([])], true),
            (large, [.list([zeros(48_564)]), zeros(1)], false),
            (large, [.list([zeros(48_563)]), zeros(1), zeros(1)], false),
            (zeros(1), [nested(LoomRuntimeLimits.valueDepth), zeros(1)], true),
            (zeros(1), [nested(LoomRuntimeLimits.valueDepth + 1), zeros(1)], false),
            (nested(LoomRuntimeLimits.valueDepth + 1), [zeros(1)], false),
            (zeros(1), [zeros(1), .int(3), zeros(1)], false),
        ]
        var exprs = [Expr(code: [.local(0), .local(1), .push(.list([.null])), .binary(.or), .binary(.add)]), Expr(code: [.slot(0), .slot(1), .each(.reduce, 0, 0)])]
        let copying = exprs
        Expr.link(&exprs)
        XCTAssertTrue(exprs[0].extendsLocal)
        let kernel = try XCTUnwrap(Kernel.build(1, exprs, speculate: false))
        var idle = 0
        _ = kernel.run([.list([]), zeros(1)], ValueBuffer([]), nil, exprs, &idle)
        idle -= outcome(copying, 1, [.list([]), zeros(1)], [], from: 0)[1].asInt ?? 0
        for (n, entry) in cases.enumerated() {
            let slots = [.list(entry.items), entry.start]
            let expected = outcome(copying, 1, slots, [], from: -4_000_000)
            XCTAssertEqual(expected[0] != .null, entry.fits, "case \(n)")
            XCTAssertTrue(outcome(exprs, 1, slots, [], from: -4_000_000) == expected, "case \(n)")
            var steps = -4_000_000
            let result = try XCTUnwrap(kernel.run(slots, ValueBuffer([]), nil, exprs, &steps), "case \(n)")
            XCTAssertTrue(result == expected[0], "kernel \(n)")
            XCTAssertEqual(.int(steps - idle), expected[1], "kernel \(n)")
        }
    }

    func testBytecodeThatTouchesTheAccumulatorKeepsTheCopyingLoop() {
        let add = Instr.binary(.add), one = Instr.push(.int(1)), list = Instr.makeList(1)
        for code: [Instr] in [
            [.local(0), .local(1), add], [.local(0), one, list, add], [.local(0), .local(1), .jumpIfFalse(5), .local(1), .jump(6), .local(2), add],
            [.local(0), .local(1), .shortCircuit(.coalesce, 4), .local(2), add], [.local(0)] + Array(repeating: one, count: 255) + [.makeList(255), add],
        ] { XCTAssertTrue(Expr.extendsLocal(code), "\(code.prefix(8))") }
        for code: [Instr] in [
            [], [add], [.local(0), add], [.local(0), one, .binary(.sub)], [.local(0), .field("a"), add], [.local(0), one, one, add], [.local(0), .makeList(1), one, add],
            [.local(0), .local(1), .jumpIfFalse(4), one, one, add], [.local(0), one, .jump(4), add], [.local(0), one, .jump(1), add], [.local(0), one, .jump(-1), add],
            [.local(0), one, .store(0), one, add], [.frame(3), .local(0), one, list, add], [.local(0)] + Array(repeating: one, count: 256) + [.makeList(256), add],
        ] { XCTAssertFalse(Expr.extendsLocal(code), "\(code.prefix(8))") }
    }

    func testRandomBodiesGiveTheValueAndTheStepsOfTheCopyingLoop() {
        var seed: UInt64 = 7
        func random(_ count: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(count))
        }
        func instruction(_ last: Int) -> Instr {
            switch random(16) {
            case 0, 1: return .local(Int32(random(3)))
            case 2: return .push(.int(random(4)))
            case 3: return .push(.list([.int(5)]))
            case 4: return .slot(0)
            case 5, 6: return .makeList(UInt16(random(3)))
            case 7, 8: return .binary([.add, .sub, .eq, .coalesce][random(4)])
            case 9: return .jump(Int32(random(last + 2)))
            case 10: return .jumpIfFalse(Int32(random(last + 2)))
            case 11: return .shortCircuit([.and, .or, .coalesce][random(3)], Int32(random(last + 2)))
            case 12: return .call(.count, 1)
            case 13: return .index
            case 14: return .unary(.not)
            default: return .each(.map, 1, 3)
            }
        }
        let items = Value.list([.list([.int(1)]), .int(2), .null, .list([]), .list([.list([.int(3)]), .int(4)])])
        var extending = 0
        for round in 0..<60_000 {
            let count = 1 + random(6)
            let body = [.local(0)] + (0..<count).map { _ in instruction(count) } + [.binary(.add)]
            var exprs = [Expr(code: body), Expr(code: [.local(3), .makeList(1)]), Expr(code: [.slot(0), .push(.list([.int(0)])), .each(.reduce, 0, 0)])]
            let copying = exprs
            Expr.link(&exprs)
            guard exprs[0].extendsLocal else { continue }
            extending += 1
            let start = random(3) == 0 ? VM.stepLimit - random(60) : 0
            XCTAssertEqual(outcome(exprs, 2, [items], [], from: start), outcome(copying, 2, [items], [], from: start), "round \(round): \(body)")
        }
        XCTAssertGreaterThan(extending, 1000)
    }
}

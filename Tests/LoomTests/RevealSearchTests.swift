import LoomCompiler
@testable import LoomCore
import XCTest

final class RevealSearchTests: XCTestCase {
    func testAJumpToAFarRowReadsNoCellsOfTheRowsBeforeIt() throws {
        let libraries = LoomLibraries([LoomLibrary(name: "probe", summary: "Sections", functions: ["title", "cells"].map {
            LoomFunction($0, ["section"], kind: .pure, access: .public, summary: "A part of a section")
        })])
        var reads: [Int] = []
        libraries.implement("probe.title") { reads.append($0[0].asInt ?? -1); return "title" }
        libraries.implement("probe.cells") { reads.append($0[0].asInt ?? -1); return ["1", "2", "3"] }
        for id in [#""a." + section + "." + item"#, #""a.\(section).\(item)""#, #"start + item"#, #"mark + section + "." + str(item)"#] {
            let runtime = LoomRuntime(document: try LoomCompiler.compile(#"""
            import probe
            state mark = "a."
            state sections = range(50)
            component Cell(section, start, item) {
                let cell = \#(id)
                Text(item).id(cell)
            }
            List {
                for section in sections key section {
                    let start = "a." + section + "."
                    VStack {
                        Text("Header").id("header")
                        if probe.title(section) != "" { Text("Title").id("title." + probe.title(section)) }
                        LazyGrid(columns: 1) {
                            for line in range(3) key line {
                                HStack {
                                    for item in probe.cells(section) key item { Cell(section: section, start: start, item: item) }
                                    if line == 2 { Text("More").id("more.\(section)") }
                                }
                            }
                        }
                    }.id("set_" + section)
                }
            }
            """#, libraries: libraries), libraries: libraries, trust: .app)
            reads = []
            XCTAssertEqual(runtime.realizeRow(withId: "set_40").flatMap(runtime.rowKey), 40, id)
            XCTAssertEqual(Set(reads).subtracting([40]), [], id)
            reads = []
            XCTAssertNil(runtime.realizeRow(withId: "none"), id)
            XCTAssertEqual(reads, [], id)
            XCTAssertEqual(runtime.realizeRow(withId: "a.30.2").flatMap(runtime.rowKey), 30, id)
            XCTAssertEqual(Set(reads), [30], id)
        }
    }

    func testASearchThatCanSkipNothingReadsNoMoreThanBefore() throws {
        for (id, cells, more) in [(#"row.kind + "." + cell"#, 1, 0), (#"mark + "." + cell"#, 3, 1)] {
            let evaluations = try [LoomTrust.app, .untrusted].map { trust -> Int in
                let runtime = LoomRuntime(document: try LoomCompiler.compile("""
                state mark = "k"
                state rows = []
                List { for row in rows key row.key { VStack { for cell in range(\(cells)) key cell { Text("Cell").id(\(id)) } } } }
                """), initialState: ["rows": .list((0..<20).map { .record(["key": .int($0), "kind": "k"]) })], trust: trust)
                let before = runtime.stats.evaluations
                XCTAssertNil(runtime.realizeRow(withId: "k.none"), id)
                return runtime.stats.evaluations - before
            }
            XCTAssertEqual(evaluations[0], evaluations[1] + more, id)
        }
    }

    func testARowAtTheEndOfALongChoiceIsFound() throws {
        let kinds = (0..<40).map { "if row == \($0) { Text(\"Row\").id(\"row-\" + row) }" }.joined(separator: " else ")
        let runtime = LoomRuntime(document: try LoomCompiler.compile("List { for row in range(40) key row { \(kinds) } }"), trust: .app)
        for row in [39, 35, 1] { XCTAssertEqual(runtime.realizeRow(withId: "row-\(row)").flatMap(runtime.rowKey), .int(row)) }
    }

    func testAnIDThatLosesOrChangesItsStartIsFound() throws {
        func key(of asked: String, _ id: String, _ start: Value, _ cells: [Value]) throws -> Value? {
            let rows: [Value] = [.record(["key": 0, "start": "other", "cells": ["1", "2"]]), .record(["key": 1, "start": start, "cells": .list(cells)])]
            let runtime = LoomRuntime(document: try LoomCompiler.compile("""
            state rows = []
            List { for row in rows key row.key { VStack { for cell in row.cells { VStack { Text("Cell").id(\(id)) }.id("fixed") } } } }
            """), initialState: ["rows": .list(rows)], trust: .app)
            return runtime.realizeRow(withId: asked).flatMap(runtime.rowKey)
        }
        let long = Value.string(String(repeating: "s", count: VM.stringLimit - 2))
        XCTAssertEqual(try key(of: "x2", #""a." + row.start + "." + cell"#, long, ["x1", "x2"]), 1)
        XCTAssertEqual(try key(of: "2", #""a." + row.start + cell + cell"#, long, ["1", "2"]), 1)
        XCTAssertEqual(try key(of: "K2", "row.start + cell", "\u{212A}", ["1", "2"]), 1)
        XCTAssertEqual(try key(of: "\u{E9}2", "row.start + cell", "e", ["1", "\u{301}2"]), 1)
        XCTAssertEqual(try key(of: "\u{E9}2", #""e" + cell"#, .null, ["1", "\u{301}2"]), 1)
        XCTAssertEqual(try key(of: "3", "row.start + cell", 1, [1, 2]), 1)
        XCTAssertEqual(try key(of: "2", "row.start + cell", .null, ["1", "2"]), 1)
        XCTAssertEqual(try key(of: "", "row.start + cell", "", ["1", ""]), 1)
        XCTAssertEqual(try key(of: "", #""a" + row.start + cell"#, long, ["1", "22"]), 1)
        XCTAssertEqual(try key(of: "true", "row.start == cell", "a", ["b", "a"]), 1)
        XCTAssertEqual(try key(of: "true2", #"(row.start == (cell == "1" ? "x" : "a")) + cell"#, "a", ["1", "2"]), 1)
        XCTAssertEqual(try key(of: "fixed", #""a." + row.start + cell"#, "b", ["1", "2"]), 0)
        XCTAssertEqual(try key(of: "other2", "row.start + cell", "other", ["1", "2"]), 0)
        XCTAssertNil(try key(of: "other3", "row.start + cell", "other", ["1", "2"]))
    }

    private func ids(below element: Element) -> [String] {
        (element.style.id.isEmpty ? [] : [element.style.id]) + element.children.flatMap(ids)
    }

    private func builtRows(_ runtime: LoomRuntime) -> [[Bool]] {
        runtime.lazyForEaches.map { ($0.lazyRows ?? []).map { $0 != nil } }
    }

    private func place(of row: Element?, in runtime: LoomRuntime) -> [Int]? {
        guard let row, let list = runtime.lazyForEaches.firstIndex(where: { $0 === row.parent }) else { return nil }
        return [list, runtime.lazyForEaches[list].lazyRows?.firstIndex { $0 === row } ?? -1]
    }

    func testRandomListsGiveTheRowOfTheSearchThatReadsEveryID() throws {
        var random = SeededNumbers(state: 7), names = 0
        func name(_ kind: String) -> String {
            names += 1
            return "\(kind)\(names)"
        }
        func id(_ records: [String], _ texts: [String]) -> String {
            let start = random.pick(["a.", "u.", "a", "set_", "e", "\u{212A}", ""]), one = random.pick(records), other = random.pick(records)
            var forms: [String] = [
                #""\#(start)1""#, #"\#(one).id"#, #"\#(one).n"#, #""\#(start)" + \#(one).id"#, #""\#(start)\(\#(one).id)""#,
                #""\#(start)" + \#(one).id + "." + \#(other).id"#, #""\(\#(one).id).\(\#(other).id)""#, #"mark + \#(one).id"#, #"mark + \#(one).id + \#(other).id"#,
            ]
            forms += [
                #"dotted(\#(one).id, \#(other).id)"#, #"(\#(one).flag ? "\#(start)1" : \#(other).id)"#, #""\#(start)" + (\#(one).flag ? \#(other).id : "1")"#,
                #"(\#(one).missing ?? \#(other).id)"#, #"str(\#(one).n) + "." + \#(other).id"#, #"\#(one).n + \#(other).n"#, #""\#(start)" + dotted(\#(one).id, \#(other).n)"#,
            ]
            for text in texts { forms += [text, #""\#(start)" + \#(text)"#, #"\#(text) + "." + \#(one).id"#] }
            return random.pick(forms)
        }
        func block(_ depth: Int, _ records: [String], _ texts: [String]) -> String {
            var texts = texts, lines: [String] = []
            for _ in 0...random(3) {
                switch random(depth == 0 ? 4 : 11) {
                case 0, 1: lines.append(#"Text("x").id(\#(id(records, texts)))"#)
                case 2, 3:
                    let text = name("text")
                    lines.append("let \(text) = \(id(records, texts))")
                    texts.append(text)
                case 4: lines.append("VStack {\n\(block(depth - 1, records, texts))\n}.id(\(id(records, texts)))")
                case 5: lines.append("HStack {\n\(block(depth - 1, records, texts))\n}")
                case 6, 7:
                    let condition = random.pick(["\(random.pick(records)).flag", "\(random.pick(records)).n > 1", "\(id(records, texts)) == \"a.1\""])
                    lines.append("if \(condition) {\n\(block(depth - 1, records, texts))\n} else {\n\(block(depth - 1, records, texts))\n}")
                case 8:
                    let at = name("at")
                    lines.append("for \(at) in range(\(random.pick(records)).n) key \(at) {\n\(block(depth - 1, records, texts + [at]))\n}")
                case 9:
                    let cell = name("cell"), at = name("at")
                    lines.append("LazyGrid(columns: 2) {\nfor \(cell), \(at) in \(random.pick(records)).cells key \(cell).key {\n\(block(depth - 1, records + [cell], texts + [at]))\n}\n}")
                default:
                    let cell = name("cell")
                    lines.append("for \(cell) in \(random.pick(records)).cells key \(cell).key {\n\(block(depth - 1, records + [cell], texts))\n}")
                }
            }
            return (lines + [#"Text("end")"#]).joined(separator: "\n")
        }
        func list() -> String {
            let section = name("section"), at = name("at"), items = random.pick(["sections", "sections", "filter(sections, x => x.flag)", "sortBy(sections, x => x.n)"])
            let content = block(2 + random(2), [section], [at]), pinned = random.pick(["", ".section(\(section).flag).sticky()"])
            return "ScrollView {\n\(random.pick(["List", "LazyGrid(columns: 2)"])) {\nfor \(section), \(at) in \(items) key \(section).key {\nVStack {\n\(content)\n}\(pinned)\n}\n}\n}"
        }
        func record(_ key: Int, _ depth: Int) -> Value {
            let ids: [Value] = ["", "a", "a.", "1", "a.1", "u.", "u.1", ".", "e", "\u{301}1", "\u{E9}1", "\u{212A}", "K", "set_1", .null, 1, 2, true]
            let cells = (0..<(depth == 0 ? 0 : random(4))).map { record($0, depth - 1) }
            return .record(["key": .int(key), "id": random.pick(ids), "n": .int(random(3)), "flag": .bool(random(2) == 0), "cells": .list(cells)])
        }

        let count = 12, others = ["", "a", "a.1", "u.1", "set_1", "K", "\u{E9}1", "none"]
        var found = 0, missing = 0, evaluations = [0, 0]
        for _ in 0..<150 {
            let views = random(2) == 0 ? list() : "ViewThatFits {\n\(list()).frame(width: 600)\n\(list())\n}"
            let source = "state sections = []\nstate mark = \"a.\"\nfunc dotted(a, b) = a + \".\" + b\n" + views
            let document: Document
            do { document = try LoomCompiler.compile(source) } catch { return XCTFail("\(error)\n\(source)") }
            var state: [String: Value] = ["sections": .list((0..<count).map { record($0, 2) })]
            func runtime(_ trust: LoomTrust) -> LoomRuntime {
                let runtime = LoomRuntime(document: document, initialState: state, trust: trust)
                LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 200, height: 30))
                return runtime
            }
            func everyID() -> [String] {
                let whole = runtime(.app)
                for _ in 0..<4 {
                    for list in whole.lazyForEaches { for row in (list.lazyRows ?? []).indices { whole.realize(list, row: row) } }
                }
                return ids(below: whole.root)
            }
            let runtimes = [runtime(.app), runtime(.untrusted)]
            for row in (0..<4).map({ _ in random(count) }) {
                for runtime in runtimes { for list in runtime.lazyForEaches { runtime.realize(list, row: row) } }
            }
            var known = others + everyID()
            for _ in 0..<12 {
                switch random(8) {
                case 0:
                    let from = random(count), to = random(count)
                    for runtime in runtimes { for list in runtime.lazyForEaches { runtime.moveRow(list, from: from, to: to) } }
                case 1:
                    let change = random(2) == 0 ? ("mark", Value.string(random.pick(["u.", "a", ""]))) : ("sections", .list((0..<count).map { record($0, 2) }))
                    state[change.0] = change.1
                    for runtime in runtimes { runtime.set(change.0, change.1) }
                    known = others + everyID()
                default: break
                }
                for runtime in runtimes { _ = runtime.flush() }
                XCTAssertEqual(ids(below: runtimes[0].root), ids(below: runtimes[1].root), source)
                let pick = random.pick(random(3) == 0 ? others : known), asked = random(6) == 0 ? pick + "1" : pick
                let before = runtimes.map(\.stats.evaluations), rows = runtimes.map { $0.realizeRow(withId: asked) }
                XCTAssertEqual(place(of: rows[0], in: runtimes[0]), place(of: rows[1], in: runtimes[1]), "\(asked.debugDescription)\n\(source)")
                XCTAssertEqual(builtRows(runtimes[0]), builtRows(runtimes[1]), "\(asked.debugDescription)\n\(source)")
                guard let place = place(of: rows[1], in: runtimes[1]) else {
                    missing += 1
                    for (index, runtime) in runtimes.enumerated() { evaluations[index] += runtime.stats.evaluations - before[index] }
                    continue
                }
                found += 1
                guard random(3) > 0 else { continue }
                for runtime in runtimes { runtime.unrealize(runtime.lazyForEaches[place[0]], row: place[1]) }
            }
            XCTAssertNil(runtimes[1].exceeded, source)
        }
        XCTAssertGreaterThan(found, 400)
        XCTAssertGreaterThan(missing, 400)
        XCTAssertLessThan(evaluations[0], evaluations[1])
    }

    func testRandomExpressionsBeginWithTheirStart() {
        var random = SeededNumbers(state: 11)
        let long = Value.string(String(repeating: "s", count: VM.stringLimit - 2)), short: [Value] = ["", "a", "a.", "\u{301}", "b", 1, .null, true, ["a"]]
        func value() -> Value { random(20) == 0 ? long : random.pick(short) }
        func code(_ depth: Int, from start: Int) -> [Instr] {
            func part(from start: Int) -> [Instr] { code(random(depth), from: start) }
            switch random(depth == 0 ? 4 : 11) {
            case 0: return [.slot(Int32(random(2)))]
            case 1: return [.local(Int32(random(4)))]
            case 2, 3: return [.push(value())]
            case 4: return part(from: start) + [.call(.str, 1)]
            case 5, 6, 7:
                let left = part(from: start)
                return left + part(from: start + left.count) + [.binary(random(4) == 0 ? .eq : .add)]
            case 8, 9:
                var parts: [Instr] = []
                let count = 1 + random(3)
                for _ in 0..<count { parts += part(from: start + parts.count) }
                return parts + [.concat(UInt16(count))]
            default:
                let condition = part(from: start), yes = part(from: start + condition.count + 1)
                let otherwise = start + condition.count + yes.count + 2
                let no = part(from: otherwise)
                var branches = condition
                branches.append(.jumpIfFalse(Int32(otherwise)))
                branches += yes
                branches.append(.jump(Int32(otherwise + no.count)))
                return branches + no
            }
        }
        var starts = 0
        for round in 0..<1_500 {
            let expression = Expr(code: code(4, from: 0)), slots = [value(), value()], locals = (0..<4).map { _ in value() }
            let text = VM.eval(expression, slots: slots, locals: locals, env: nil).text
            for local in 0...4 {
                guard let start = expression.start(before: local) else { continue }
                XCTAssertFalse(start.code.contains { if case let .local(read) = $0 { return read >= local } else { return false } }, "round \(round) local \(local)")
                guard case let .string(first) = VM.eval(start, slots: slots, locals: locals, env: nil) else { continue }
                starts += 1
                XCTAssertTrue(text.isEmpty || Array(text.utf8.prefix(first.utf8.count)) == Array(first.utf8), "round \(round) local \(local)")
            }
        }
        XCTAssertGreaterThan(starts, 400)
    }
}

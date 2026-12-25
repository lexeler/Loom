import LoomCompiler
import LoomCore
import XCTest

final class RepeatedScanLintTests: XCTestCase {
    private static let state = "state items = []\nstate others = []\nstate me = 1\nstate open = false\n"

    private static func list(_ row: String, over items: String = "items") -> String {
        "ScrollView { List { for row in \(items) key row.id { \(row) } } }"
    }

    private static let warned = [
        list("Text(str(count(items, x => x.parent == row.id)))"),
        list("Text(\"\\(row.name) \\(count(items, x => x.parent == row.id))\")"),
        list("Text(first(items, x => x.id == row.parent).name)"),
        list("Text(find(items, x => row.parent == x.id)?.name ?? \"-\")"),
        list("Text(any(items, x => x.parent == row.id) ? \"has\" : \"none\")"),
        list("Text(str(count(filter(items ?? [], x => x.on && x.parent == row.id))))", over: "items ?? []"),
        list("VStack { for child in filter(items, x => x.parent == row.id) key child.id { Text(child.name) } }"),
        list("let parent = row.parent\nText(first(items, x => x.id == parent).name)"),
        list("Text(join(map(others, o => first(items, x => x.id == o.id)?.name ?? \"-\"), \",\"))"),
        list("Text(first(items, x => x.id == row?.parent)?.name ?? \"-\")"),
        list("Card { Text(row.name) }\nText(str(sum(items, x => x.size)))") + "\ncomponent Card() { content }",
        "component Card() { content }\nScrollView { Card { for row in items key row.id { Text(str(count(items, x => x.parent == row.id))) } } }",
        "ScrollView { LazyGrid(columns: 2) { for row in items key row.id { Text(str(count(items, x => x.parent == row.id))) } } }",
        "ScrollView { List { Text(\"head\")\nfor row in items key row.id { Text(str(sum(items, x => x.size))) }\nText(\"foot\") } }",
        "type Task { id: number, parent: number, size: number }\nstate tasks: [Task] = []\nfunc most(all: [Task]) -> number = maxBy(all, x => x.size).size\nScrollView { List { for task in tasks key task.id { Text(str(task.size / most(tasks))) } } }",
        "type Task { id: number, parent: number, size: number }\nstate tasks: [Task] = []\nScrollView { List { for task in tasks key task.id { Text(str(count(filter(tasks, x => x.parent == task.id)))) } } }",
        list("Text(str(sum(items, x => x.size)))"),
        list("Text(str(row.size / sum(items, x => x.size)))", over: "sortBy(items, x => x.size)"),
        list("let total = sum(items, x => x.size)\nText(str(total))"),
        list("if open { Text(str(sum(items, x => x.size))) }"),
        list("Text(open ? str(sum(items, x => x.size)) : str(row.id))"),
        list("if row.size < maxBy(items, x => x.size).size { Text(row.name) }"),
        list("Text(row.name).opacity(row.size / maxBy(items, x => x.size).size)"),
        "func top() = maxBy(items, x => x.size).size\n" + list("Text(str(row.size / top()))"),
        "func total(all) = sum(all, x => x.size)\n" + list("Text(str(total(items)))"),
        "func total(all) { let sizes = map(all, x => x.size)\nreturn sum(sizes, x => x) }\n" + list("Text(str(total(items)))"),
        "func shown() = filter(items, x => !x.off)\n" + list("Text(str(count(shown())))", over: "shown()"),
        "func shown() = filter(items, x => !x.off)\nScrollView { List { for row, i in shown() key row.id { ZStack { Text(row.name)\nif i < count(shown()) - 1 { Divider() } } } } }",
        "ScrollView { let all = items\nList { for row in all key row.id { Text(str(sum(items, x => x.size))) } } }",
        "ScrollView { List { for group in items key group.id { VStack { for row in group.rows key row.id { Text(str(sum(group.rows, x => x.size))) } } } } }",
        "ScrollView { List { for row in items key str(row.id) + str(count(items)) + str(sum(items, x => x.size)) { Text(row.name) } } }",
        "VStack { for row in items key row.id { Text(str(sum(items, x => x.size))) } }",
        "VStack { Text(str(count(filter(items, x => any(items, y => y.parent == x.id))))) }",
        "VStack { Text(join(map(items, x => str(x.size / sum(items, y => y.size))), \",\")) }",
        "VStack { let used = filter(items, x => count(items, y => y.parent == x.id) > 0)\nText(str(count(used))) }",
        "VStack { let labels = map(items, x => first(items, y => y.id == x.parent)?.name ?? \"-\")\nText(join(labels, \",\")) }",
        "func own() = any(items, x => x.id == me) ? me : 0\nfunc others2() = filter(items, x => x.id != own())\nVStack { Text(str(count(others2()))) }",
        "func own() = any(items, x => x.id == me) ? me : 0\nfunc ordered() { let list = filter(items, x => x.id == own()) + filter(items, x => x.id != own())\nreturn map(list, x => x.name) }\nVStack { Text(join(ordered(), \",\")) }",
        "func own() = any(items, x => x.id == me) ? me : 0\nfunc ordered() { let sign = \"-\"\nreturn join(map(filter(items, x => x.id != own()), x => x.name), sign) }\nVStack { Text(ordered()) }",
        "func names() = map(items, x => first(items, y => y.id == x.parent)?.name ?? \"-\")\nVStack { Text(join(names(), \",\")) }",
        list("let all = items\nText(str(count(all, x => x.id == row.parent)))"),
        "func own() = any(items, x => x.id == me) ? me : 0\nfunc rest() { let sign = 1\ncount(filter(items, x => x.id != own())) + sign }\non tap() { if open { return }\nme = 2 }\nVStack { Text(str(rest())) }",
    ]

    private static let silent = [
        "func picked() = filter(items, x => x.id == me)\nVStack { for row, i in picked() key row.id { Text(row.name)\nif i < count(picked()) - 1 { Divider() } } }",
        "VStack { let picked = filter(items, x => x.on && x.id == me)\nfor row, i in picked key row.id { Text(row.name)\nif i < count(picked, x => x.on) { Divider() } } }",
        "func picked() = filter(items, x => !(x.id != me))\nVStack { for row in picked() key row.id { Text(str(count(picked()))) } }",
        "func picked() = filter(items, x => contains([me], x.id) && x.kind != \"a\")\nVStack { for row in picked() key row.id { Text(str(count(picked()))) } }",
        "VStack { if count(items) <= 5 { for row in items key row.id { Text(str(sum(items, x => x.size))) } } }",
        "component Rows(items) { VStack { for row in items key row.id { Text(str(sum(items, x => x.size))) } } }\nVStack { Rows(items: [1, 2]) }",
        "func names(all) = map(all.rows, x => count(all.rows, y => y.parent == x.id))\nVStack { Text(join(names(me), \",\")) }",
        "VStack { let on = filter(items, x => x.on)\nfor row in items key row.id { Text(str(any(on, x => x.id == row.parent))) } }",
        "func paired() { let on = filter(items, x => x.on)\nreturn filter(items, e => any(on, x => x.id == e.parent)) }\nVStack { Text(str(count(paired()))) }",
        "component Rows(all) { List { for row in all key row.id { Text(str(sum(all, x => x.size))) } } }\nScrollView { Rows(all: items) }",
        "func names(all) = map(all, x => count(all, y => y.parent == x.id))\nVStack { Text(join(names(items), \",\")) }",
        "component Days(days) { VStack { for day in days key day { Text(str(count(filter(days, x => x != day)))) } } }\nVStack { Days(days: [1, 2, 3]) }",
        "func place(sizes, v) = map(sizes, (s, i) => i == count(sizes, x => x < v) ? v : s)\nVStack { Text(join(place([1, 10, 100], me), \",\")) }",
        "func without(all, kind) = filter(all, x => x.kind != kind)\nVStack { for row in without(items, \"a\") key row.id { Text(str(count(without(others, \"b\")))) } }",
        "func only(all, id) = filter(all, x => x.id == id)\nVStack { for row in only(items, me) key row.id { Text(str(sum(items, x => x.size))) } }",
        list("Text(str(count(items, x => x.parent == row.id)))", over: "filter(items, x => x.id == me)"),
        "VStack { for row in items key row.id { VStack { for row in filter(row.rows, x => x.on) key row.id { Text(str(count(filter(row.rows, x => x.on)))) } } } }",
        list("Text(str(count(items)))"),
        list("Text(str(sum(row.sizes, x => x)))"),
        list("Text(row.name).onTap { me = first(items, x => x.id == row.parent).id }"),
        list("if row.id == me { Text(str(sum(items, x => x.size))) }"),
        list("if row.id == me { for c in filter(items, x => x.parent == row.id) key c.id { Text(c.name) } }"),
        list("if row.kind == \"list\" { Text(str(count(items, x => x.parent == row.id))) }"),
        list("Text(me == row.id ? str(count(items, x => x.parent == row.id)) : \"\")"),
        list("Text(str(row.id == me && any(items, x => x.parent == row.id)))"),
        list("Text(row.title ?? first(items, x => x.id == row.parent).name)"),
        list("let chosen = row.id == me\nif chosen { Text(str(sum(items, x => x.size))) }"),
        list("Text(str(sum(items, x => x.size))).hidden(row.id != me)", over: "slice(items, 0, 20)"),
        list("VStack { Text(str(sum(items, x => x.size))) }.hidden(row.id != me)"),
        list("HStack { for k in [\"a\", \"b\"] key k { Text(str(count(items, x => x.kind == k))) } }"),
        list("Text(join(map(row.rows ?? [], o => first(items, x => x.id == o.id)?.name ?? \"-\"), \",\"))"),
        list("Text(str(count(items, x => x.parent == row.id && random(1) < 2)))"),
        list("Text(join(map(row.rows ?? [], o => str(sum(items, x => x.size))), \",\"))"),
        list("Text(str(count(items, x => x.size > row.size)))"),
        list("Text(str(count(items, x => x.id == row.id || x.on)))"),
        list("Text(str(count(items, (x, i) => i > 0 && x.parent == row.id)))"),
        list("Text(str(all(items, x => x.parent == row.id)))"),
        list("Text(str(sum(items, x => x.size)))", over: "slice(items, 0, 50)"),
        list("Text(str(sum(items, x => x.size)))", over: "unique(map(items, x => x.kind))"),
        list("Text(str(sum(items, x => x.size)))", over: "filter(items, x => x.id == me)"),
        list("Text(str(sum(others, x => x.size)))"),
        list("Text(str(sum(items, x => x.size * random(1))))"),
        list("Shown(row: row) { Text(str(sum(items, x => x.size))) }") + "\ncomponent Shown(row) { if row.id == me { content } }",
        list("Shown(text: str(sum(items, x => x.size)), row: row)") + "\ncomponent Shown(text, row) { if row.id == me { Text(text) } }",
        "ScrollView { let total = sum(items, x => x.size)\nList { for row in items key row.id { Text(str(row.size / total)) } } }",
        "ScrollView { List { for group in items key group.id { VStack { for row in group.rows key row.id { Text(str(sum(group.sizes, x => x))) } } } } }",
        "ScrollView { List { for a in items key a.id { Text(a.name) }\nfor b in items key b.id { Text(b.name) } } }",
        "let kinds = [\"a\", \"b\"]\nVStack { for kind in kinds { Text(str(count(kinds, x => x == kind))) } }",
        "let kinds = [\"a\", \"b\"]\nText(str(count(filter(kinds, x => any(kinds, y => y == x)))))",
        "VStack { for kind in [1, 2, 3] { Text(str(count(items, x => x.kind == kind))) } }",
        "VStack { Text(str(sum(filter(items, x => x.on), x => x.size))) }",
        "VStack { Text(str(count(filter(slice(items, 0, 50), x => any(items, y => y.parent == x.id))))) }",
        "VStack { Text(str(count(filter(items, x => x.kind != \"emoji\" || count(filter(items, s => s.kind == \"spoiler\" && s.size > x.size)) == 0)))) }",
        "func shown(list) { let spoilers = filter(list ?? [], s => s.kind == \"spoiler\")\nreturn filter(list ?? [], e => e.kind != \"emoji\" || count(filter(spoilers, s => s.size > e.size)) == 0) }\nVStack { Text(str(count(shown(items)))) }",
        "func depth(id) = id == nil ? 0 : 1 + depth(first(items, x => x.id == id).parent)\nVStack { Text(str(depth(nil))) }",
        "VStack { TextField(text: $me).id(\"a\")\nfor a in focusedField { Text(str(count(focusedField, b => b == a))) } }",
        "VStack { let items = others\nfor row in items key row.id { let items = row.rows\nText(str(sum(items, x => x.size))) } }",
        "VStack { let groups = groupBy(items, x => str(x.parent))\nfor row in items key row.id { Text(str(count(groups[str(row.id)] ?? []))) } }",
    ]

    private func warnings(_ source: String, modules: LoomModuleResolver? = nil) throws -> [CompileError] {
        var found: [CompileError] = []
        _ = try LoomCompiler.compile(Self.state + source, modules: modules, performanceChecks: true, warnings: { found.append($0) })
        return found.filter { $0.message.contains("goes through the whole list ") }
    }

    func testARepeatedSearchIsReported() throws {
        for source in Self.warned {
            let found = try warnings(source)
            XCTAssertFalse(found.isEmpty, source)
            XCTAssertFalse(found.contains(where: \.strict))
            XCTAssertEqual(Set(found.map { "\($0.line):\($0.column)" }).count, found.count, source)
        }
    }

    func testWorkThatMayBeDoneOnceStaysQuiet() throws {
        for source in Self.silent { XCTAssertEqual(try warnings(source).map(\.description), [], source) }
    }

    func testTheMessageNamesTheCallTheListAndTheLoop() throws {
        let advice = " Work it out once before that, or build a dictionary there with groupBy and look each item up in it (the troubleshooting topic, Search a list once)"
        XCTAssertEqual(try warnings(Self.list("Text(str(count(items, x => x.parent == row.id)))")).map(\.description), ["5:60: count goes through the whole list items again for every item of the loop at 5:21." + advice])
        XCTAssertEqual(try warnings("func own() = any(items, x => x.id == me) ? me : 0\nfunc rest() = filter(items ?? [], x => x.id != own())\nText(str(count(rest())))").map(\.description), ["6:48: own goes through the whole list items again for every item of the filter at 6:15." + advice])
    }

    func testTheMessageNamesTheSearchAndNotWhatIsAroundIt() throws {
        let total = "func total() = sum(items, x => x.size)\n"
        XCTAssertEqual(try warnings(Self.list("Text(str(sum(items, x => x.size) + count(items, x => x.on)))")).map { $0.message.prefix(5) }, ["sum g", "count"])
        XCTAssertEqual(try warnings(total + Self.list("Text(str(total()))")).map { $0.message.prefix(6) }, ["total "])
    }

    func testOnlyACheckLooksForRepeatedSearches() throws {
        var found: [CompileError] = []
        _ = try LoomCompiler.compile(Self.state + Self.list("Text(str(sum(items, x => x.size)))"), warnings: { found.append($0) })
        XCTAssertFalse(found.contains { $0.message.contains("goes through the whole list ") })
    }

    func testWarningsComeInTheOrderOfTheDocumentAndPastARecursiveFunction() throws {
        let row = "for row in items key row.id { Text(str(sum(items, x => x.size))) }"
        let source = "func up(id) = id == nil ? 0 : 1 + up(first(items, x => x.id == id).parent)\nVStack { \(row)\nRows() }\ncomponent Rows() { VStack { \(row) } }"
        XCTAssertEqual(try warnings(source).map(\.line), [6, 8])
    }

    func testThePlacesFoundInTheAppAreReported() throws {
        let sender = "state account = [\"senders\": []]\nstate chosen = nil\nfunc senderId() = chosen ?? find(account.senders, p => p.current)?.id ?? 0\n"
        let places = [
            (sender + "VStack { let ordered = filter(account.senders, p => p.id == senderId()) + filter(account.senders, p => p.id != senderId())\nText(str(count(ordered))) }", ["8:61", "8:112"]),
            (sender + "VStack { let sender = find(account.senders, p => p.id == senderId())\nText(sender.name) }", ["8:58"]),
            ("func visible() = filter(items ?? [], x => !x.gone)\nVStack { for link, i in visible() key link.id { Text(link.name)\nif i < count(visible()) - 1 { Divider() } } }", ["7:14"]),
            ("state info = [\"mask\": []]\nfunc rights() = filter(info.mask, r => r != me)\nfunc canTransfer() = all(info.mask, r => contains(rights(), r))\nText(str(canTransfer()))", ["7:51"]),
        ]
        for (source, expected) in places { XCTAssertEqual(try warnings(source).map { "\($0.line):\($0.column)" }, expected, source) }
    }

    func testTheWorkIsBounded() throws {
        func chain(_ first: String, _ step: (Int) -> String) -> String {
            "func f0(a) = \(first)\n" + (1..<60).map { "func f\($0)(a) = \(step($0 - 1))\n" }.reversed().joined() + Self.list("Text(str(f59(row)))")
        }
        for source in [
            chain("sum(items, x => x.size + count(a))") { "f\($0)(a) + f\($0)([a])" },
            chain("filter(items, x => x.on)") { "filter(f\($0)(a), x => count(f\($0)(x)) > 0)" },
            "func odd(a) = sum(items, x => even(x)) + even(a)\nfunc even(a) = sum(items, x => odd(x)) + odd(a)\n" + Self.list("Text(str(odd(row)))"),
        ] { _ = try warnings(source) }
        let loops = (0..<500).map { "for row in items key row.id { Text(str(sum(items, x => x.size + \($0)))) }\n" }.joined()
        XCTAssertEqual(try warnings("VStack { \(loops) }").count, 100)
    }

    func testFunctionsNestedTooDeeplyAreLeftAlone() throws {
        func chain(_ functions: Int, _ depth: Int) -> String {
            let open = String(repeating: "abs(", count: depth), close = String(repeating: ")", count: depth)
            return "func f0(a) = sum(items, x => x.size)\n" + (1..<functions).reversed().map { "func f\($0)(a) = \(open)f\($0 - 1)(a)\(close)\n" }.joined() + Self.list("Text(str(f\(functions - 1)(row.id - row.id)))\nText(str(sum(items, x => x.size)))")
        }
        XCTAssertEqual(try warnings(chain(8, 4)).count, 1)
        XCTAssertEqual(try warnings(chain(33, 60)).map(\.description), [])
        let sums = Self.list("Text(str(sum(items, x => x.size)))\nText(str(\((0..<70).map(String.init).joined(separator: " + "))))")
        XCTAssertEqual(try warnings(sums).map(\.description), [])
    }

    func testLongNamesAreNotCopiedAtEveryCall() throws {
        let long = String(repeating: "n", count: 60_000), parameters = (0..<16).map { "\(long)\($0)" }.joined(separator: ", ")
        let states = (0..<30).map { "state s\($0) = []\n" }.joined(), searches = (0..<30).map { "sum(s\($0), x => x)" }.joined(separator: " + ")
        let calls = String(repeating: "Text(str(f(\((0..<16).map(String.init).joined(separator: ", ")))))\n", count: 1000)
        let source = states + "func f(\(parameters)) = \(searches)\n" + Self.list("Text(str(sum(items, x => x.size)))") + "\nVStack { \(calls) }"
        let start = DispatchTime.now().uptimeNanoseconds
        _ = try LoomCompiler.compile(Self.state + source)
        let middle = DispatchTime.now().uptimeNanoseconds
        XCTAssertEqual(try warnings(source).count, 1)
        XCTAssertLessThan(DispatchTime.now().uptimeNanoseconds - middle, 3 * (middle - start))
    }

    private func doubledPath(_ levels: Int) -> String {
        "func f0(a) = a.x\n" + (1..<levels).map { "func f\($0)(a) = f\($0 - 1)(f\($0 - 1)(a))\n" }.joined() + "VStack { Text(str(count(f\(levels - 1)(items), x => x.on))) }"
    }

    func testAPathThatDoublesWithEveryCallIsDropped() throws {
        XCTAssertEqual(try warnings(doubledPath(48)).map(\.description), [])
    }

    func testAStringWithRawControlCharactersGivesNoWarning() throws {
        let search = "str(count(filter(items, x => any(items, y => y.parent == x.id))))"
        XCTAssertEqual(try warnings("VStack { Text(\"\\(\(search)) \\(me)\") }").count, 1)
        XCTAssertEqual(try warnings("VStack { Text(\"\u{1}\(search)\u{2} \\(me)\") }").map(\.description), [])
    }

    func testLongNamesAreNotPrinted() throws {
        let long = String(repeating: "n", count: 5000), path = "items" + String(repeating: ".next", count: 60)
        for source in [
            "state \(long) = []\n" + Self.list("Text(str(count(\(long), x => x.parent == row.id)))", over: long),
            "ScrollView { List { for \(long) in items key \(long).id { Text(str(count(items, x => x.parent == \(long).id))) } } }",
            "func \(long)() = map(items, x => sum(items, y => y.size))\nVStack { Text(str(count(\(long)()))) }",
            Self.list("Text(str(count(\(path), x => x.parent == row.id)))", over: path),
            "func \(long)() = sum(items, x => x.size)\n" + Self.list("Text(str(\(long)()))"),
        ] { for warning in try warnings(source) { XCTAssertLessThan(warning.message.utf8.count, 700) } }
    }

    func testAComponentShownTwiceIsReportedOnce() throws {
        let rows = "component Rows() { List { for row in items key row.id { Text(str(sum(items, x => x.size))) } } }\n"
        XCTAssertEqual(try warnings(rows + "VStack { ScrollView { Rows() }\nScrollView { Rows() } }").map(\.line), [5])
    }

    func testAnImportedModuleIsNotReviewed() throws {
        let modules: LoomModuleResolver = { path, _ in
            LoomModuleSource(id: path, text: "component Rows(all) { List { for row in all key row.id { Text(str(sum(all, x => x.size))) } } }\nfunc total(all) = sum(all, x => x.size)")
        }
        XCTAssertEqual(try warnings("import \"./rows.loom\"\nScrollView { Rows(all: items)\nList { for row in items key row.id { Text(str(total(items))) } } }", modules: modules).map(\.description), [])
    }
}

import Foundation
import LoomCompiler
import LoomCore
import XCTest

final class AsyncRowHeightLintTests: XCTestCase {
    private func libraries() -> LoomLibraries {
        LoomLibraries.standard.merged(with: LoomLibraries([LoomLibrary(name: "sample", summary: "Test requests", functions: [
            LoomFunction("fetch", ["id"], kind: .async, returnType: "string", summary: "Fetch a value."),
            LoomFunction("cached", [], kind: .source, returnType: "string", summary: "Read a value.")
        ])]))
    }

    private let loading = "Rect().frame(height: 24).onAppear { result = await sample.fetch(row) }"
    private let loaded = "Rect().frame(height: 64)"

    private func document(_ body: String, container: String = "List(spacing: 0)", state: String = "state result = nil", loopModifier: String = "") -> String {
        """
        import sample
        state rows = [1, 2]
        \(state)
        ScrollView {
            \(container) {
                for row in rows key row {
                    \(body)
                }\(loopModifier)
            }
        }.frame(height: 200)
        """
    }

    private func check(_ source: String, libraries: LoomLibraries? = nil) throws -> [CompileError] {
        var warnings: [CompileError] = []
        let libraries = libraries ?? self.libraries()
        let plain = try LoomCompiler.compile(source, libraries: libraries)
        let checked = try LoomCompiler.compile(source, libraries: libraries, performanceChecks: true, warnings: { warnings.append($0) })
        XCTAssertEqual(plain.encoded(), checked.encoded())
        return warnings.filter { $0.message.hasPrefix("This list row changes height") }
    }

    func testCheckedRowKeepsExistingGlassWarningAndAlsoReportsHeightChange() throws {
        let source = document("VStack { if result == nil { \(loading) } else { \(loaded) } }.glass(radius: 12)")
        var ordinary: [CompileError] = [], checked: [CompileError] = []
        let libs = libraries()
        let plain = try LoomCompiler.compile(source, libraries: libs, warnings: { ordinary.append($0) })
        let linted = try LoomCompiler.compile(source, libraries: libs, performanceChecks: true, warnings: { checked.append($0) })
        XCTAssertEqual(plain.encoded(), linted.encoded())
        let oldGlass = ordinary.filter { $0.message.hasPrefix("glass in every row") }
        let newGlass = checked.filter { $0.message.hasPrefix("glass in every row") }
        XCTAssertEqual(oldGlass.count, 1)
        XCTAssertEqual(newGlass.map(\.message), oldGlass.map(\.message))
        XCTAssertEqual(newGlass.map(\.line), oldGlass.map(\.line))
        XCTAssertEqual(newGlass.map(\.column), oldGlass.map(\.column))
        XCTAssertEqual(newGlass.first?.line, 7)
        XCTAssertFalse(ordinary.contains { $0.message.hasPrefix("This list row changes height") })
        XCTAssertEqual(checked.filter { $0.message.hasPrefix("This list row changes height") }.map(\.line), [6])
    }

    func testRequestThatChangesMeasuredHeightWarnsAtTheRow() throws {
        let source = document("if result == nil { \(loading) } else { \(loaded) }")
        let warnings = try check(source)
        XCTAssertEqual(warnings.count, 1)
        XCTAssertEqual(warnings.first?.line, 6)
        XCTAssertFalse(warnings.first?.strict ?? true)
        XCTAssertTrue(warnings.first?.message.contains("24.0 to 64.0") ?? false)
        XCTAssertTrue(warnings.first?.message.contains("Reserve the same height") ?? false)
    }

    func testOrdinaryCompilationKeepsExistingWarningsButDoesNotRunPerformanceChecks() throws {
        let source = document("if result == nil { \(loading) } else { \(loaded) }") + "\nVStack { for item in rows key item { Text(item) } }"
        let libs = libraries()
        var ordinary: [CompileError] = []
        let plain = try LoomCompiler.compile(source, libraries: libs, warnings: { ordinary.append($0) })
        var checkedWarnings: [CompileError] = []
        let checked = try LoomCompiler.compile(source, libraries: libs, performanceChecks: true, warnings: { checkedWarnings.append($0) })
        XCTAssertEqual(plain.encoded(), checked.encoded())
        XCTAssertEqual(ordinary.filter { $0.message.hasPrefix("This for loop builds every row") }.count, 1)
        XCTAssertEqual(ordinary.map(\.message), checkedWarnings.filter { !$0.message.hasPrefix("This list row changes height") }.map(\.message))
        XCTAssertEqual(checkedWarnings.filter { $0.message.hasPrefix("This list row changes height") }.count, 1)
    }

    func testReversedConditionAndRowAppearanceRequestWarn() throws {
        let reversed = document("if nil != result { \(loaded) } else { \(loading) }")
        let outer = document("VStack { if result == nil { Rect().frame(height: 24) } else { \(loaded) } }.onAppear { result = await sample.fetch(row) }")
        XCTAssertEqual(try check(reversed).count, 1)
        XCTAssertEqual(try check(outer).count, 1)
        XCTAssertEqual(try check(document("if result == nil { \(loading) } else { \(loaded) }", container: "LazyVStack")).count, 1)
    }

    func testPerRowRequestUpdatesTheSameMissingRecordEntry() throws {
        let direct = "if result[row] == nil { Rect().frame(height: 24).onAppear { result[row] = await sample.fetch(row) } } else { \(loaded) }"
        let bound = "if result[row.id] == nil { Rect().frame(height: 24).onAppear { let response = await sample.fetch(row.id); result[row.id] = response } } else { \(loaded) }"
        let guarded = "VStack { if result[row] == nil { Rect().frame(height: 24) } else { \(loaded) } }.onAppear { if result[row] == nil { result[row] = await sample.fetch(row) } }"
        let record = "state result = [:]"
        XCTAssertEqual(try check(document(direct, state: record)).count, 1)
        XCTAssertEqual(try check(document(guarded, state: record)).count, 1)
        let records = document(bound, state: record)
            .replacingOccurrences(of: "state rows = [1, 2]", with: #"state rows = [["id": 1], ["id": 2]]"#)
            .replacingOccurrences(of: "key row {", with: "key row.id {")
        XCTAssertEqual(try check(records).count, 1)
        XCTAssertEqual(try check(document("ZStack { \(direct) }.frame(height: 64)", state: record)).count, 0)
        XCTAssertEqual(try check(document(direct.replacingOccurrences(of: "result[row] = await", with: "result[row + 1] = await"), state: record)).count, 0)
        XCTAssertEqual(try check(document(direct.replacingOccurrences(of: "result[row] = await", with: "result[row] = nil; result[row] = await"), state: record)).count, 0)
        XCTAssertEqual(try check(document(direct.replacingOccurrences(of: "await sample.fetch(row) }", with: "await sample.fetch(row); result[row] = nil }"), state: record)).count, 0)
        XCTAssertEqual(try check(document(direct.replacingOccurrences(of: "result[row] == nil", with: "row == nil"), state: record)).count, 0)
    }

    func testOnlyAProvablyEmptyCollectionStaysQuiet() throws {
        let source = document("if result == nil { \(loading) } else { \(loaded) }")
        XCTAssertEqual(try check(source.replacingOccurrences(of: "for row in rows key row", with: "for row in [] key row")).count, 0)
        XCTAssertEqual(try check(source.replacingOccurrences(of: "for row in rows key row", with: "for row in [:] key row")).count, 0)
        XCTAssertEqual(try check(source.replacingOccurrences(of: "state rows = [1, 2]", with: "state rows = []")).count, 1)
        for items in ["[1, 2]", "slice(rows, 0, 2)"] {
            let bounded = source.replacingOccurrences(of: "for row in rows key row", with: "for row in \(items) key row")
            let warnings = try check(bounded)
            XCTAssertEqual(warnings.map(\.line), [7], "point to the loading view for a statically bounded loop")
            XCTAssertNil(warnings.first?.file)
        }
    }

    func testAHeightHintIsNotASizeReservation() throws {
        let source = document("if result == nil { \(loading) } else { \(loaded) }", loopModifier: ".rowHeight(64)")
        XCTAssertEqual(try check(source).count, 1)
    }

    func testGoodAndUncertainDocumentsStayQuiet() throws {
        let conditional = "if result == nil { \(loading) } else { \(loaded) }"
        let cases = [
            document("ZStack { \(conditional) }.frame(height: 64)"),
            document("if result == nil { \(loading.replacingOccurrences(of: "24", with: "64")) } else { \(loaded) }"),
            document("if result == nil { Rect().frame(height: 24).onTap { result = await sample.fetch(row) } } else { \(loaded) }"),
            document("if result == nil { Rect().frame(height: 24).onAppear { result = \"ready\" } } else { \(loaded) }"),
            document("if result == nil { Rect().frame(height: 24) } else { \(loaded) }", state: "state result = nil from sample.cached()"),
            document(conditional, state: "state result = nil from sample.cached()"),
            document("if result == nil { \(loading) } else { Image(\"host:photo\") }"),
            document("if result == nil { \(loading) } else { Rect().frame(height: row * 20) }"),
            document("if result == nil { \(loading) } else { \(loaded).transition(\"fade\") }"),
            document("\(conditional)", container: "HList"),
            document("\(conditional)", container: "List(.horizontal)"),
            document("\(conditional)", container: "LazyGrid(columns: 2)"),
            document("\(conditional)", container: "VStack"),
            document("\(conditional)\nRect().frame(height: 100)"),
            document("\(conditional)", state: "state result = \"cached\""),
            document("Image(\"host:photo\")")
        ]
        for (index, source) in cases.enumerated() {
            XCTAssertEqual(try check(source).count, 0, "good document \(index)")
        }
    }

    func testDifferentChecksAtTheSameComponentLoopBothWarn() throws {
        let source = """
        import sample
        state items = [1, 2]
        state result = nil
        component Rows(items) {
            for row in items key row {
                if result == nil { \(loading) } else { \(loaded) }
            }
        }
        VStack {
            Rows(items: items)
            ScrollView { List { Rows(items: items) } }.frame(height: 200)
        }
        """
        var warnings: [CompileError] = []
        _ = try LoomCompiler.compile(source, libraries: libraries(), performanceChecks: true, warnings: { warnings.append($0) })
        XCTAssertEqual(warnings.filter { $0.message.hasPrefix("This for loop builds every row") }.map(\.line), [5])
        XCTAssertEqual(warnings.filter { $0.message.hasPrefix("This list row changes height") }.map(\.line), [5])
    }

    func testIndependentRecordRepliesChangeOnlyTheirOwnRow() throws {
        let libs = libraries()
        var requests: [Int: LoomCall] = [:]
        libs.implementAsync("sample.fetch") { args, call in
            if let key = args.first?.asInt { requests[key] = call }
        }
        let body = "if result[row] == nil { Rect().frame(height: 24).onAppear { result[row] = await sample.fetch(row) } } else { \(loaded) }"
        let doc = try LoomCompiler.compile(document(body, state: "state result = [:]"), libraries: libs)
        let session = LoomLayoutSession(document: doc, measurer: FixedMeasurer(), libraries: libs, trust: .app, visibleRowsOnly: true)
        let viewport = CGSize(width: 180, height: 200)
        _ = session.layout(in: viewport)
        let rows = try XCTUnwrap(session.runtime.lazyForEaches.first)
        XCTAssertEqual(rows.rowHeightList, [24, 24])
        _ = session.runAppearanceHandlers()
        XCTAssertEqual(Set(requests.keys), [1, 2])
        try XCTUnwrap(requests[2]).reply(.string("second"))
        let deadline = Date().addingTimeInterval(1)
        while session.runtime.value(of: "result") == .record(LoomRecord()) && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        _ = session.layout(in: viewport)
        XCTAssertEqual(rows.rowHeightList, [24, 64])
        try XCTUnwrap(requests[1]).reply(.string("first"))
        let nextDeadline = Date().addingTimeInterval(1)
        while session.runtime.value(of: "result") != .record(LoomRecord(["1": .string("first"), "2": .string("second")])) && Date() < nextDeadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        _ = session.layout(in: viewport)
        XCTAssertEqual(rows.rowHeightList, [64, 64])
        XCTAssertEqual(session.runtime.value(of: "result"), .record(LoomRecord(["1": .string("first"), "2": .string("second")])))
    }

    func testActualDelayedRequestChangesTheBadRowButNotTheReservedRow() throws {
        let conditional = "if result == nil { \(loading) } else { \(loaded) }"
        let viewport = CGSize(width: 180, height: 200)
        for (body, initial) in [(conditional, 24.0), ("ZStack { \(conditional) }.frame(height: 64)", 64.0)] {
            let libs = libraries()
            var requests: [LoomCall] = []
            libs.implementAsync("sample.fetch") { _, call in requests.append(call) }
            let doc = try LoomCompiler.compile(document(body), libraries: libs)
            let session = LoomLayoutSession(document: doc, measurer: FixedMeasurer(), libraries: libs, trust: .app, visibleRowsOnly: true)
            _ = session.layout(in: viewport)
            let rows = try XCTUnwrap(session.runtime.lazyForEaches.first)
            XCTAssertEqual(rows.rowHeightList, [CGFloat(initial), CGFloat(initial)])
            _ = session.runAppearanceHandlers()
            XCTAssertFalse(requests.isEmpty)
            XCTAssertEqual(session.runtime.value(of: "result"), .null)
            for call in requests { call.reply(.string("ready")) }
            let deadline = Date().addingTimeInterval(1)
            while session.runtime.value(of: "result") == .null && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            }
            XCTAssertEqual(session.runtime.value(of: "result"), .string("ready"))
            _ = session.layout(in: viewport)
            XCTAssertEqual(rows.rowHeightList, [64, 64])
        }
    }
}

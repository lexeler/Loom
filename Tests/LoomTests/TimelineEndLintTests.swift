import Foundation
import LoomCompiler
import LoomCore
import XCTest

final class TimelineEndLintTests: XCTestCase {
    private func warnings(_ source: String, prelude: String? = nil, modules: LoomModuleResolver? = nil) throws -> [CompileError] {
        var ordinary: [CompileError] = [], checked: [CompileError] = []
        let plain = try LoomCompiler.compile(source, prelude: prelude, modules: modules, performanceChecks: false, warnings: { ordinary.append($0) })
        let linted = try LoomCompiler.compile(source, prelude: prelude, modules: modules, performanceChecks: true, warnings: { checked.append($0) })
        XCTAssertEqual(plain.encoded(), linted.encoded())
        XCTAssertFalse(ordinary.contains { $0.message.hasPrefix("these keyframes end at") })
        return checked.filter { $0.message.hasPrefix("these keyframes end at") }
    }

    private func view(_ modifiers: String) -> String {
        """
        state on = false
        state run = 0
        state shown = 1
        VStack {
            Text("Saved")
                \(modifiers)
        }
        """
    }

    func testFadeOutWithoutItsLastOpacityWarnsAtTheKeyframes() throws {
        let found = try warnings(view(".keyframes(opacity: [1, 0], duration: 0.2, restart: run)"))
        XCTAssertEqual(found.map(\.line), [6])
        XCTAssertEqual(found.map(\.message), ["these keyframes end at opacity 0, but the view itself has opacity 1, so the view is visible again as soon as they end. Add .opacity(0) to the view (the keyframes play as before) (loom docs animation)"])
    }

    func testEveryTrackThatEndsAwayFromTheViewWarns() throws {
        for (modifiers, fix) in [
            (".keyframes(scale: [1, 1.4], duration: 0.2)", ".scale(1.4)"),
            (".keyframes(x: [0, 300], duration: 0.2)", ".offset(x: 300)"),
            (".offset(y: 12).keyframes(y: [12, -8], duration: 0.2)", ".offset(y: -8)"),
            (".keyframes(rotation: [0, 45], duration: 0.2)", ".rotation(45)"),
            (".keyframes(blur: [0, 6], duration: 0.2)", ".blur(6)"),
            (".opacity(0).keyframes(opacity: [0, 1], duration: 0.2)", ".opacity(1)"),
            (".keyframes(opacity: [0, 1], duration: 0.2, autoreverse: true)", ".opacity(0)"),
            (".keyframes(opacity: [1, 0], duration: 0.2, repeat: 3)", ".opacity(0)"),
            (".keyframes(opacity: [shown, 0], duration: 0.2)", ".opacity(0)"),
        ] {
            let found = try warnings(view(modifiers))
            XCTAssertEqual(found.count, 1, modifiers)
            XCTAssertTrue(found.first?.message.contains("Add \(fix) to the view") == true, "\(modifiers): \(found.map(\.message))")
            XCTAssertEqual(try warnings(view(fix + modifiers.replacingOccurrences(of: ".opacity(0).key", with: ".key").replacingOccurrences(of: ".offset(y: 12)", with: ""))).count, 0, modifiers)
        }
    }

    func testComputedLastValueThatMissesTheViewOffersBothRepairs() throws {
        let source = "func settle(t) = 0.9 + 0.1 * (1 - pow(2.718281828459045, 0 - 2 * t))\nVStack { Text(\"Code\").keyframes(scale: map(range(31), k => settle(k / 60)), duration: 0.5) }"
        XCTAssertEqual(try warnings(source).map(\.message), ["these keyframes end at scale 0.963, but the view itself has scale 1, so the view jumps as soon as they end. Add .scale(0.963) to the view (the keyframes play as before) or end them at 1 (loom docs animation)"])
        XCTAssertEqual(try warnings(source.replacingOccurrences(of: "duration: 0.5", with: "duration: 0.5, repeat: true")).count, 0)
    }

    func testTimelineThatRunsOnlyAtTimesAsksForTheSameCondition() throws {
        let found = try warnings(view(".keyframes(opacity: on ? [1, 0] : [], duration: 0.2)"))
        XCTAssertEqual(found.count, 1)
        XCTAssertTrue(found.first?.message.contains(".opacity(condition ? 0 : 1)") == true)
        XCTAssertEqual(try warnings(view(".opacity(on ? 0 : 1).keyframes(opacity: on ? [1, 0] : [], duration: 0.2)")).count, 0)
    }

    func testComponentCallWarnsAtTheModifierOfTheDocumentAndPreludeStaysQuiet() throws {
        let prelude = """
        component Badge(t) { Text(t).padding(4) }
        component Ghost(t) { Text(t).keyframes(opacity: [1, 0], duration: 0.2) }
        component Hidden(t, alpha = 1) { Text(t).opacity(alpha) }
        """
        XCTAssertEqual(try warnings("VStack {\n    Badge(t: \"a\")\n        .keyframes(opacity: [1, 0], duration: 0.2)\n}", prelude: prelude).map(\.line), [3])
        XCTAssertEqual(try warnings("VStack { Ghost(t: \"a\") }", prelude: prelude).count, 0)
        XCTAssertEqual(try warnings("VStack { Hidden(t: \"a\", alpha: 0).keyframes(opacity: [1, 0], duration: 0.2) }", prelude: prelude).count, 0)
    }

    func testComponentUsedTwiceWarnsOnce() throws {
        XCTAssertEqual(try warnings("component Ghost(t) { Text(t).keyframes(opacity: [1, 0], duration: 0.2) }\nVStack { Ghost(t: \"a\"); Ghost(t: \"b\") }").map(\.line), [1])
    }

    func testKeyframesOfTheCallReplaceThoseOfTheComponent() throws {
        func page(_ inner: String, _ outer: String) -> String { "component Pulse(t) { Text(t).keyframes(\(inner), duration: 0.2) }\nVStack {\n    Pulse(t: \"a\").keyframes(\(outer), duration: 0.2)\n}" }
        XCTAssertEqual(try warnings(page("scale: [1, 1.2, 1]", "opacity: [1, 0]")).map(\.line), [3])
        XCTAssertEqual(try warnings(page("opacity: [1, 0]", "scale: [1, 1.2]")).map(\.line), [3])
        XCTAssertEqual(try warnings(page("opacity: [1, 0]", "scale: [1, 1.2, 1]")).count, 0)
    }

    func testKeyframesOfThePreludeOverThoseOfTheDocumentStayQuiet() throws {
        let prelude = "component Holder() { content }\ncomponent Fade() { Holder { content }.keyframes(opacity: [1, 0], duration: 0.2) }\ncomponent Plain() { Holder { content }.padding(4) }"
        let source = "VStack { Fade { Text(\"a\").keyframes(scale: [1, 1.2, 1], duration: 0.2) } }"
        XCTAssertEqual(try warnings(source, prelude: prelude).count, 0)
        XCTAssertEqual(try warnings(source.replacingOccurrences(of: "1.2, 1]", with: "1.2]"), prelude: prelude).count, 0)
        XCTAssertEqual(try warnings(source.replacingOccurrences(of: "1.2, 1]", with: "1.2]").replacingOccurrences(of: "Fade", with: "Plain"), prelude: prelude).count, 1)
    }

    func testEveryUseOfARepeatedComponentIsChecked() throws {
        let card = "component Card() { VStack { Text(\"a\"); Text(\"b\"); Text(\"c\") }.keyframes(opacity: [1, 0], duration: 0.2) }\n"
        XCTAssertEqual(try warnings(card + "VStack { Card().opacity(0); Card() }").map(\.line), [1])
        XCTAssertEqual(try warnings(card + "VStack { Card().keyframes(scale: [1, 1.2, 1], duration: 0.2); Card() }").map(\.line), [1])
        XCTAssertEqual(try warnings(card + "VStack {\n    Card().opacity(0)\n    Card().keyframes(scale: [1, 1.2], duration: 0.2)\n}").map(\.line), [4])
        XCTAssertEqual(try warnings(card + "VStack { Card().opacity(0); Card().opacity(0) }").count, 0)
    }

    func testTimelinesThatEndWhereTheViewRestsStayQuiet() throws {
        let good = [
            ".opacity(0).keyframes(opacity: [1, 0], duration: 0.2)",
            ".keyframes(opacity: [1, 0], duration: 0.2).opacity(0)",
            ".keyframes(opacity: [0, 1], duration: 0.2, curve: \"easeOut\")",
            ".keyframes(opacity: on ? [0, 1] : [], duration: 0.2, restart: run)",
            ".keyframes(scale: [1, 1.14, 1], times: [0, 0.45, 1], curves: [\"easeOut\", \"easeInOut\"], duration: 0.4)",
            ".keyframes(rotation: [0, 360], duration: 0.4)",
            ".keyframes(rotation: [0, -15, 15, 0], duration: 0.4)",
            ".offset(x: 40).keyframes(x: [0, 40], duration: 0.4)",
            ".keyframes(x: [100, 0], y: [20, 0], duration: 0.4)",
            ".keyframes(opacity: [1, 0], duration: 0.4, autoreverse: true)",
            ".keyframes(opacity: [1, 0.3], duration: 1, repeat: true)",
            ".keyframes(opacity: [1, 0.3], duration: 1, repeat: on)",
            ".keyframes(y: [-130, -26], duration: 0.7, repeat: true, curve: \"linear\")",
            ".keyframes(opacity: [1, 0.3], duration: 1, repeat: 1.5)",
            ".keyframes(opacity: [1, 0], duration: 1, autoreverse: on)",
            ".keyframes(opacity: [1, 0], duration: 1).scrub(by: shown)",
            ".keyframes(opacity: [1, shown], duration: 1)",
            ".keyframes(opacity: map([1, 0], v => v * shown), duration: 1)",
            ".opacity(shown).keyframes(opacity: [1, 0], duration: 1)",
            ".opacity(on ? 0 : 1).keyframes(opacity: on ? [1, 1, 0] : [], times: [0, 0.625, 1], duration: 0.4)",
            ".opacity(0).keyframes(opacity: [1, 0], scale: [1, 0.4, 0.12], y: [0, -20], duration: 0.4)",
            ".opacity(shown).keyframes(scale: [1, 2], duration: 0.4)",
            ".hidden(on).keyframes(scale: [1, 2], duration: 0.4)",
            ".keyframes(shadowOpacity: [0, 0.9, 0], duration: 0.4)",
            ".keyframes(opacity: [1], duration: 0.4)",
            ".keyframes(opacity: on ? shown : nil, duration: 0.4)",
        ]
        for modifiers in good { XCTAssertEqual(try warnings(view(modifiers)).map(\.message), [], modifiers) }
        XCTAssertEqual(good.count, 26)
    }

    func testViewsThatShowNothingStayQuiet() throws {
        for body in [
            "Spacer().frame(width: 0, height: 0).keyframes(opacity: [1, 0], y: [0, -5], duration: 0.28).id(\"motion\")",
            "ZStack {}.id(\"dismiss\").keyframes(opacity: on ? [1, 0] : [], duration: 0.2)",
            "ZStack { Text(\"a\").keyframes(scale: [1, 0], duration: 0.2) }.opacity(on ? 1 : 0)",
            "ZStack { Text(\"a\").keyframes(scale: [1, 0], duration: 0.2) }.opacity(0).keyframes(opacity: [1, 0], duration: 0.2)",
        ] { XCTAssertEqual(try warnings("state on = false\nVStack { \(body) }").count, 0, body) }
        XCTAssertEqual(try warnings("VStack { ZStack {}.frame(width: 9, height: 9).background(.card).keyframes(opacity: [1, 0], duration: 0.2) }").count, 1)
    }

    func testDocumentsOfTheRepositoryStayQuiet() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        var timelines = 0
        for folder in ["Sources", "Devkit", "Tests"] {
            for case let file as URL in FileManager.default.enumerator(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)! where file.pathExtension == "loom" && !file.lastPathComponent.hasSuffix(".test.loom") {
                guard let source = try? String(contentsOf: file, encoding: .utf8), source.contains(".keyframes(") else { continue }
                var found: [String] = []
                guard (try? LoomCompiler.compile(source, performanceChecks: true, warnings: { found.append($0.message) })) != nil else { continue }
                timelines += source.components(separatedBy: ".keyframes(").count - 1
                XCTAssertEqual(found.filter { $0.hasPrefix("these keyframes end at") }, [], file.lastPathComponent)
            }
        }
        XCTAssertGreaterThanOrEqual(timelines, 6)
    }

    func testTheWarningCarriesTheRepairOnlyWhereItIsCertain() throws {
        func fix(_ modifiers: String) throws -> CompileFix? {
            let source = view(modifiers)
            let found = try XCTUnwrap(try warnings(source).first)
            if let fix = found.fix {
                let units = Array(source.utf16)
                XCTAssertEqual(String(decoding: units[fix.offset..<fix.offset + fix.old.utf16.count], as: UTF16.self), fix.old, "the place is the one of the old text")
            }
            return found.fix
        }
        XCTAssertEqual(try fix(".keyframes(opacity: [1, 0], duration: 0.2)")?.new, "opacity(0).keyframes")
        XCTAssertEqual(try fix(".keyframes(opacity: [1, 0], scale: [1, 0.5], duration: 0.2)")?.new, "opacity(0).scale(0.5).keyframes")
        XCTAssertEqual(try fix(".keyframes(x: [0, 24], duration: 0.2)")?.new, "offset(x: 24).keyframes")
        XCTAssertEqual(try fix(".keyframes(opacity: [1, -0.4], duration: 0.2)")?.new, "opacity(0).keyframes")
        XCTAssertNil(try fix(".opacity(0.5).keyframes(opacity: [1, 0], duration: 0.2)"), "the view has an opacity already")
        XCTAssertNil(try fix(".offset(y: 3).keyframes(x: [0, 24], duration: 0.2)"), "the view has an offset already")
        XCTAssertNil(try fix(".keyframes(opacity: on ? [1, 0] : [], duration: 0.2)"), "the end depends on a condition")
        XCTAssertNil(try fix(".keyframes(opacity: [1, 0], x: on ? [0, 24] : [], duration: 0.2)"), "one of two tracks is not certain")
    }

    func testTheRepairOfAComponentOrALoopIsLeftToThePerson() throws {
        let component = try warnings("component Ghost(t) { Text(t).keyframes(opacity: [1, 0], duration: 0.2) }\nVStack { Ghost(t: \"a\"); Ghost(t: \"b\") }")
        XCTAssertEqual(component.map(\.line), [1])
        XCTAssertNil(component.first?.fix)
        let loop = try warnings("state rows = [1, 2]\nVStack { for r in rows { Text(\"a\").keyframes(opacity: [1, 0], duration: 0.2) } }")
        XCTAssertEqual(loop.count, 1)
        XCTAssertEqual(loop.first?.fix?.new, "opacity(0).keyframes")
    }
}

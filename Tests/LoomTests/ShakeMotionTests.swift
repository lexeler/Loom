import LoomCompiler
import LoomCore
import XCTest

final class ShakeMotionTests: XCTestCase {
    private var runtimes: [LoomRuntime] = []

    private func root(_ source: String) throws -> Element {
        let runtime = LoomRuntime(document: try LoomCompiler.compile(source), trust: .app)
        runtimes.append(runtime)
        return try XCTUnwrap(runtime.root)
    }

    func testAShakeSwingsFourTimesAndEndsInPlace() {
        XCTAssertEqual(LoomShakeMotion.duration, 0.32, accuracy: 1e-9)
        let frames = LoomShakeMotion.keyframes
        XCTAssertEqual(frames.values["x"], [-LoomShakeMotion.distance, LoomShakeMotion.distance])
        XCTAssertEqual(frames.duration, LoomShakeMotion.step)
        XCTAssertEqual(frames.repeatCount, Float(LoomShakeMotion.repeats))
        XCTAssertTrue(frames.autoreverse)
        for swing in 0..<4 {
            let start = Double(swing) * 0.08
            XCTAssertEqual(LoomShakeMotion.offset(at: start + 0.02), 0, accuracy: 1e-6)
            XCTAssertEqual(LoomShakeMotion.offset(at: start + 0.04), 3, accuracy: 1e-6)
            XCTAssertEqual(LoomShakeMotion.offset(at: start + 0.06), 0, accuracy: 1e-6)
        }
        XCTAssertEqual(LoomShakeMotion.offset(at: 0), -3)
        XCTAssertEqual([-1, 0.32, 5].map(LoomShakeMotion.offset), [0, 0, 0])
    }

    func testShakePlanFollowsOneRuleAcrossInputsContainersAndSecrets() throws {
        let root = try root("""
        state text = ""
        state code = ""
        VStack {
            Rect().id("box")
            HStack { TextField("wrapped", text: $text).id("wrapped") }.id("row")
            TextField("secret").secretField("auth.password")
            TextField("hidden").secretField("auth.hidden").hidden(true)
            CodeField(count: 4, code: $code).id("code")
            CodeField(count: 4).secretField("auth.code")
            TimePicker(value: ["hours": 1, "minutes": 2]).id("time")
            KeyEntry(text: "", selection: [0, 0]).id("shortcut")
            Rect().id("shared")
            TextField("other").secretField("shared")
        }
        """)
        let box = try XCTUnwrap(LoomInputLookup.element(id: "box", in: root))
        let row = try XCTUnwrap(LoomInputLookup.element(id: "row", in: root))
        let wrapped = try XCTUnwrap(LoomInputLookup.element(id: "wrapped", in: root))
        let secret = try XCTUnwrap(LoomInputLookup.secretField(named: "auth.password", in: root))
        let code = try XCTUnwrap(LoomInputLookup.element(id: "code", in: root))
        let secretCode = try XCTUnwrap(LoomInputLookup.secretField(named: "auth.code", in: root))
        let time = try XCTUnwrap(LoomInputLookup.element(id: "time", in: root))
        let shared = try XCTUnwrap(LoomInputLookup.element(id: "shared", in: root))

        XCTAssertTrue(LoomShakeMotion.isDescendant(row, of: row))
        XCTAssertTrue(LoomShakeMotion.isDescendant(wrapped, of: row))
        XCTAssertFalse(LoomShakeMotion.isDescendant(row, of: wrapped))
        XCTAssertFalse(LoomShakeMotion.isDescendant(box, of: row))
        XCTAssertNil(LoomInputLookup.secretField(named: "auth.hidden", in: root))

        guard case let .element(e1, beep: b1) = LoomShakeMotion.plan(id: "box", in: root, silent: false) else { return XCTFail() }
        XCTAssertTrue(e1 === box && b1)
        guard case let .element(e2, beep: b2) = LoomShakeMotion.plan(id: "box", in: root, silent: true) else { return XCTFail() }
        XCTAssertTrue(e2 === box && !b2)
        guard case let .input(e3, silent: s3) = LoomShakeMotion.plan(id: "row", in: root, silent: false) else { return XCTFail() }
        XCTAssertTrue(e3 === wrapped && !s3)
        guard case let .input(e4, silent: s4) = LoomShakeMotion.plan(id: "auth.password", in: root, silent: true) else { return XCTFail() }
        XCTAssertTrue(e4 === secret && s4)
        guard case let .codeFieldEmptyCell(e5) = LoomShakeMotion.plan(id: "code", in: root, silent: true) else { return XCTFail() }
        XCTAssertTrue(e5 === code)
        guard case let .element(e6, beep: b6) = LoomShakeMotion.plan(id: "code", in: root, silent: false) else { return XCTFail() }
        XCTAssertTrue(e6 === code && b6)
        guard case let .codeFieldEmptyCell(e7) = LoomShakeMotion.plan(id: "auth.code", in: root, silent: true) else { return XCTFail() }
        XCTAssertTrue(e7 === secretCode)
        guard case let .element(e8, beep: b8) = LoomShakeMotion.plan(id: "time", in: root, silent: true) else { return XCTFail() }
        XCTAssertTrue(e8 === time && !b8)
        guard case .beep = LoomShakeMotion.plan(id: "shortcut", in: root, silent: false) else { return XCTFail() }
        guard case .none = LoomShakeMotion.plan(id: "shortcut", in: root, silent: true) else { return XCTFail() }
        guard case .beep = LoomShakeMotion.plan(id: "missing", in: root, silent: false) else { return XCTFail() }
        guard case .none = LoomShakeMotion.plan(id: "missing", in: root, silent: true) else { return XCTFail() }
        guard case let .element(e9, beep: b9) = LoomShakeMotion.plan(id: "shared", in: root, silent: false) else { return XCTFail() }
        XCTAssertTrue(e9 === shared && b9)
    }

    func testWholePlanTargetsOnlyTheElementWithId() throws {
        let root = try root("""
        state text = ""
        VStack {
            HStack { TextField("secret").secretField("card") }.id("card")
            TextField("direct", text: $text).id("direct")
            TextField("onlySecret").secretField("onlySecret")
            KeyEntry(text: "", selection: [0, 0]).id("shortcut")
        }
        """)
        let card = try XCTUnwrap(LoomInputLookup.element(id: "card", in: root))
        let direct = try XCTUnwrap(LoomInputLookup.element(id: "direct", in: root))
        let shortcut = try XCTUnwrap(LoomInputLookup.element(id: "shortcut", in: root))

        guard case let .whole(w1, beep: b1) = LoomShakeMotion.wholePlan(id: "card", in: root) else { return XCTFail() }
        XCTAssertTrue(w1 === card && b1)
        guard case let .whole(w2, beep: b2) = LoomShakeMotion.wholePlan(id: "direct", in: root, silent: true) else { return XCTFail() }
        XCTAssertTrue(w2 === direct && !b2)
        guard case let .whole(w3, beep: b3) = LoomShakeMotion.wholePlan(id: "shortcut", in: root) else { return XCTFail() }
        XCTAssertTrue(w3 === shortcut && b3)
        guard case .beep = LoomShakeMotion.wholePlan(id: "onlySecret", in: root) else { return XCTFail() }
        guard case .beep = LoomShakeMotion.wholePlan(id: "missing", in: root) else { return XCTFail() }
        guard case .none = LoomShakeMotion.wholePlan(id: "missing", in: root, silent: true) else { return XCTFail() }
    }

    func testADigitGrowsPastItsSizeAndRests() {
        let first = LoomCodeDigitMotion.entering(at: 0)
        XCTAssertEqual([first.rise, first.opacity], [5, 0])
        XCTAssertEqual(first.scale, 0.1, accuracy: 1e-9)
        XCTAssertGreaterThan(stride(from: 0, to: 0.2, by: 0.01).map { LoomCodeDigitMotion.entering(at: $0).scale }.max() ?? 0, 1)
        XCTAssertEqual(LoomCodeDigitMotion.entering(at: 0.199).scale, 1, accuracy: 0.002)
        let last = LoomCodeDigitMotion.entering(at: 0.2)
        XCTAssertEqual([last.rise, last.scale, last.opacity], [0, 1, 1])
    }

    func testALeavingDigitShrinksFromItsOpacity() {
        XCTAssertEqual(LoomCodeDigitMotion.leaving(at: 0, from: 0.5).opacity, 0.5)
        let last = LoomCodeDigitMotion.leaving(at: 0.2, from: 0.5)
        XCTAssertEqual(last.scale, 0.01, accuracy: 1e-9)
        XCTAssertEqual(last.opacity, 0)
    }
}

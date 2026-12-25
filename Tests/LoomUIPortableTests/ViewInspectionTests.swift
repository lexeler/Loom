#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@_spi(LoomTools) @testable import LoomUI
import XCTest

final class ViewInspectionTests: XCTestCase {
    private static let source = """
    state log = []
    state on = false
    state tab = 1
    state name = "Ann"
    state pin = "sample-code"
    VStack(alignment: .leading, spacing: 0) {
        Text("Pale title").foreground("#999999").frame(width: 120, height: 20).id("title")
        HStack(spacing: 7) {
            Button { Rect().frame(width: 40, height: 28) }.id("send").onTap { log.append("send") }
            Button { Rect().frame(width: 40, height: 28) }.id("sendOff").onTap { log.append("sendOff") }.disabled(true)
            Rect().frame(width: 40, height: 28).id("why").onTap { log.append("why") }.disabled(true)
            Rect().frame(width: 40, height: 28).id("busy").onTap { log.append("busy") }.busy(true)
            Toggle(isOn: $on).frame(width: 40, height: 28).id("toggle")
            Toggle(isOn: $on).frame(width: 40, height: 28).id("toggleOff").disabled(true)
        }.frame(height: 28).id("row")
        HStack(spacing: 0) {
            Text("Continue").frame(width: 80, height: 24)
        }.id("next").onTap { log.append("next") }
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 100, height: 40).id("first").onTap { log.append("first") }
                Rect().frame(width: 100, height: 40).id("below").onTap { log.append("below") }
            }
        }.frame(width: 100, height: 40).id("list")
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 100, height: 24).id("under").onTap { log.append("under") }
            Rect().frame(width: 100, height: 24).id("over").onTap { log.append("over") }
        }.id("pile")
        HStack(spacing: 0) {
            Rect().frame(width: 10, height: 10).id("small").onTap { log.append("small") }
            Rect().frame(width: 40, height: 24).id("clear").onTap { log.append("clear") }.opacity(0)
            Rect().frame(width: 40, height: 24).id("hidden").onTap { log.append("hidden") }.hidden(true)
            Segments(titles: ["One", "Two"], binding: $tab).frame(width: 120, height: 24).id("tabs")
        }.frame(height: 24)
        HStack(spacing: 0) {
            TextField("Name", text: $name).frame(width: 80, height: 24).id("name")
            TextField("Name", text: $name).frame(width: 80, height: 24).id("nameOff").disabled(true)
            TextField("Code", text: $pin).secure().frame(width: 80, height: 24).id("pin")
        }
        Rect().fill("accent").frame(width: 400, height: 10).id("wide")
        Spacer()
    }.frame(width: 320, height: 240).background("background").id("page")
    """

    private func makeView() throws -> LoomView {
        let view = LoomView(document: try LoomCompiler.compile(Self.source, sourceID: "inspection.loom"), context: LoomUIContext(theme: .light, localize: { $0 }),
                            frame: CGRect(x: 0, y: 0, width: 320, height: 240), trust: .app)
        view.updateNow()
        return view
    }

    private func element(_ id: String, in view: LoomView) throws -> Element { try XCTUnwrap(view.element(id: id), id) }

    private func log(_ view: LoomView) -> [String] { view.runtime.value(of: "log")?.asList?.compactMap(\.asString) ?? [] }

    func testIDLookupIncludesTheRootAndHiddenElements() throws {
        let view = try makeView()
        let row = try element("row", in: view)
        XCTAssertIdentical(view.element(id: "row", within: row), row)
        XCTAssertNil(view.element(id: "hidden", within: row))
        let hidden = try element("hidden", in: view)
        XCTAssertTrue(view.elements { $0 === hidden }.isEmpty)
    }

    func testRowsCarryPlaceStateAndColor() throws {
        let view = try makeView()
        let rows = Dictionary(uniqueKeysWithValues: view.inspectionRows().compactMap { row in (row["id"] as? String).map { ($0, row) } })
        let expected: [(id: String, frame: [Int], tappable: Bool, visible: Bool, clippedBy: [String]?)] = [
            ("page", [0, 0, 320, 240], false, true, nil),
            ("title", [0, 0, 120, 20], false, true, nil),
            ("send", [0, 20, 40, 28], true, true, nil),
            ("sendOff", [47, 20, 40, 28], false, true, nil),
            ("why", [94, 20, 40, 28], true, true, nil),
            ("toggle", [188, 20, 40, 28], true, true, nil),
            ("toggleOff", [235, 20, 40, 28], false, true, nil),
            ("next", [0, 48, 80, 24], true, true, nil),
            ("below", [0, 112, 100, 40], true, false, ["list"]),
            ("under", [0, 112, 100, 24], true, true, nil),
            ("clear", [10, 136, 40, 24], true, false, nil),
            ("hidden", [0, 136, 0, 0], true, false, nil),
            ("pin", [160, 160, 80, 24], false, true, nil),
            ("wide", [0, 184, 400, 10], false, true, ["viewport"])
        ]
        for (id, frame, tappable, visible, clippedBy) in expected {
            let row = try XCTUnwrap(rows[id], id)
            XCTAssertEqual(row["frame"] as? [Int], frame, id)
            XCTAssertEqual(row["tappable"] as? Bool ?? false, tappable, id)
            XCTAssertEqual(row["visible"] as? Bool, visible, id)
            XCTAssertEqual(row["clippedBy"] as? [String], clippedBy, id)
        }
        XCTAssertEqual((rows["title"]?["style"] as? [String: Any])?["foreground"] as? String, "#999999FF")
        XCTAssertNotNil(rows["title"]?["measurement"])
        XCTAssertEqual(rows["pin"]?["secure"] as? Bool, true)
        XCTAssertEqual(view.agentTree(limit: 400, element: "row").compactMap { $0["id"] as? String }, ["row", "send", "sendOff", "why", "busy", "toggle", "toggleOff"])
    }

    func testFindingsUseTheViewsOwnAreaUnlessOneIsGiven() throws {
        let view = try makeView()
        func rules(_ findings: [[String: Any]], _ rule: String) -> [String] { findings.filter { $0["rule"] as? String == rule }.map { "\($0)" } }
        let findings = view.layoutFindings()
        XCTAssertEqual(findings.filter { $0["rule"] as? String == "overflow" }.count, 1, "\(findings)")
        XCTAssertEqual(rules(findings, "contrast").count, 1, "\(findings)")
        XCTAssertEqual(rules(view.layoutFindings(safeArea: CGRect(x: 0, y: 0, width: 400, height: 240)), "overflow"), [])
    }

    func testATapFollowsTheRulesOfTheMac() throws {
        let cases: [(id: String, taken: Bool, automated: [String], direct: [String], problem: String?)] = [
            ("send", true, ["send"], ["send"], nil),
            ("sendOff", true, [], [], nil),
            ("why", true, ["why"], ["why"], nil),
            ("busy", true, [], [], nil),
            ("toggle", true, ["on"], ["on"], nil),
            ("toggleOff", true, [], [], nil),
            ("first", true, ["first"], ["first"], nil),
            ("below", false, [], ["below"], "it is clipped by #list (x 0, y 112, 100×40); scroll to it with scroll(…, id:)"),
            ("under", true, ["under"], ["under"], nil),
            ("over", true, ["over"], ["over"], nil),
            ("clear", false, [], ["clear"], "it is hidden or fully transparent"),
            ("hidden", false, [], ["hidden"], "it is hidden or fully transparent"),
            ("title", false, [], [], "it does not respond to taps; give it .onTap { … }, or tap the Button, Toggle or other control itself")
        ]
        func ran(_ view: LoomView) -> [String] { log(view) + (view.runtime.value(of: "on")?.isTruthy == true ? ["on"] : []) }
        for (id, taken, automated, direct, problem) in cases {
            let view = try makeView()
            XCTAssertEqual(view.automationTapProblem(try element(id, in: view)), problem, id)
            XCTAssertEqual(view.automationTap(try element(id, in: view)), taken, id)
            XCTAssertEqual(ran(view), automated, id)
            let other = try makeView()
            other.tap(try element(id, in: other))
            XCTAssertEqual(ran(other), direct, id)
        }
    }

    func testATapReportsItsPoint() throws {
        let source = "state at = []\nVStack(alignment: .leading, spacing: 0) { Rect().frame(width: 40, height: 20).margin(leading: 30, top: 10).id(\"spot\").onTap { at = [x, y, rootX, rootY] }; Spacer() }"
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 200, height: 100), trust: .app)
        view.updateNow()
        for (local, x, y) in [(nil, 20, 10), (CGPoint(x: 3, y: 4), 3, 4)] as [(CGPoint?, Double, Double)] {
            view.tap(try element("spot", in: view), at: local)
            XCTAssertEqual(view.runtime.value(of: "at")?.asList?.compactMap(\.asDouble), [x, y, 30 + x, 10 + y])
        }
    }

    func testMovedScaledAndTurnedViewsAreInspectedAndTappedWhereTheyAreDrawn() throws {
        let source = """
        state at = []
        ZStack(alignment: .topLeading) {
            ZStack { Rect().frame(width: 20, height: 10).offset(x: 30, y: 5).id("moved").onTap { at = [x, y, rootX, rootY] } }.offset(x: 4, y: 40)
            Rect().frame(width: 20, height: 10).scale(2).margin(leading: 100, top: 20).id("scaled").onTap { at = [x, y, rootX, rootY] }
            ZStack { Rect().frame(width: 20, height: 10).rotation(90).id("turned").onTap { at = [x, y, rootX, rootY] } }.scale(2).margin(leading: 100, top: 100)
            Rect().frame(width: 20, height: 10).offset(x: 250).id("gone").onTap { at = [] }
        }.frame(width: 200, height: 200)
        """
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 200, height: 200), trust: .app)
        view.updateNow()
        func at() -> [Double] { view.runtime.value(of: "at")?.asList?.compactMap(\.asDouble) ?? [] }
        let rows = Dictionary(uniqueKeysWithValues: view.inspectionRows().compactMap { row in (row["id"] as? String).map { ($0, row["frame"] as? [Int]) } })
        for (id, frame, root) in [("moved", [34, 45, 20, 10], [37, 49]), ("scaled", [90, 15, 40, 20], [96, 23]), ("turned", [100, 85, 20, 40], [112, 91])] as [(String, [Int], [Double])] {
            XCTAssertEqual(rows[id], frame, id)
            for local in [nil, CGPoint(x: 3, y: 4)] {
                XCTAssertTrue(view.automationTap(try element(id, in: view), at: local), id)
                let tapped = at()
                guard tapped.count == 4 else { return XCTFail("\(id) \(tapped)") }
                XCTAssertEqual(Array(tapped[..<2]), local.map { [Double($0.x), Double($0.y)] } ?? [10, 5], id)
                if local != nil { XCTAssertEqual(tapped[2...].map { ($0 * 1000).rounded() / 1000 }, root, id) }
                XCTAssertTrue(view.click(at: CGPoint(x: tapped[2], y: tapped[3])), id)
                XCTAssertEqual(at().count, 4, id)
                for (a, b) in zip(tapped, at()) { XCTAssertEqual(a, b, accuracy: 0.001, "\(id) \(tapped) \(at())") }
            }
        }
        XCTAssertEqual(view.automationTapProblem(try element("gone", in: view))?.hasPrefix("it is outside the 200×200 viewport (x 250, y 0, 20×10)"), true)
        XCTAssertFalse(view.automationTap(try element("gone", in: view)))
    }

    func testTappableQueriesPassOverWhatIsHiddenOrSecret() throws {
        let view = try makeView()
        XCTAssertEqual(view.findTappable("continue")?.style.id, "next")
        XCTAssertEqual(view.findTappable("below")?.style.id, "below")
        for query in ["clear", "hidden", "sample", "Pale"] { XCTAssertNil(view.findTappable(query), query) }
    }

    func testTypingReachesVisibleEnabledFields() throws {
        let view = try makeView()
        XCTAssertTrue(view.automationType("a", into: try element("name", in: view)))
        XCTAssertEqual(view.runtime.value(of: "name"), .string("Anna"))
        for id in ["nameOff", "title", "send"] { XCTAssertFalse(view.automationType("a", into: try element(id, in: view)), id) }
        XCTAssertEqual(view.runtime.value(of: "name"), .string("Anna"))
        XCTAssertTrue(view.automationType("7", into: try element("pin", in: view)))
        XCTAssertEqual(view.runtime.value(of: "pin"), .string("sample-code7"))
        view.updateNow()
        let row = try XCTUnwrap(view.agentTree(limit: 400, element: "pin").first)
        XCTAssertEqual(row["secure"] as? Bool, true)
        XCTAssertFalse(view.agentTree(limit: 400, details: true).description.contains("sample-code"))
    }
}
#endif

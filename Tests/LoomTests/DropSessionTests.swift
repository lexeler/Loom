@testable import LoomCore
import XCTest

private final class DropSurface: GestureSurface {
    private(set) var looks = 0
    private(set) var relayouts = 0

    func element(_ session: LoomDropSession, _ x: CGFloat, _ y: CGFloat) -> Element? {
        looks += 1
        return hit(runtime.root, CGPoint(x: x, y: y), session.accepts)?.0
    }

    @discardableResult
    func hover(_ session: LoomDropSession, _ x: CGFloat, _ y: CGFloat) -> Bool {
        session.hover(in: runtime, over: { element(session, x, y) }, relayout: { relayouts += 1; updateNow() })
    }

    func drop(_ session: LoomDropSession, _ x: CGFloat, _ y: CGFloat) -> Bool {
        session.drop(on: hit(runtime.root, CGPoint(x: x, y: y), session.lands)?.0, in: runtime)
    }

    var log: [String] { list("log").map(\.text) }
}

final class DropSessionTests: XCTestCase {
    private func fixture(_ name: String) throws -> String {
        try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/\(name).loom"), encoding: .utf8)
    }
    private func cards() throws -> String { try fixture("drop-cards") }

    private func files(_ paths: String...) -> LoomDropSession {
        LoomDropSession(LoomDropContents(kinds: DropKinds.files, files: paths))
    }

    func testAViewHearsTheDragOnceWhenItEntersAndOnceWhenItLeaves() throws {
        let surface = try DropSurface(cards()), session = files("/a")
        XCTAssertFalse(session.isTaken)
        XCTAssertTrue(surface.hover(session, 50, 50))
        XCTAssertEqual(surface.log, ["page in", "card in"])
        XCTAssertEqual(surface.relayouts, 1)
        XCTAssertTrue(surface.hover(session, 60, 60))
        XCTAssertEqual(surface.log.count, 2)
        XCTAssertEqual(surface.relayouts, 1)
        XCTAssertTrue(surface.hover(session, 150, 50))
        XCTAssertEqual(surface.log.suffix(2), ["card out", "sign in"])
        XCTAssertFalse(surface.hover(session, 450, 50))
        XCTAssertEqual(surface.log.suffix(2), ["sign out", "page out"])
    }

    func testTheEndOfADragIsReportedOnce() throws {
        let surface = try DropSurface(cards()), session = files("/a")
        surface.hover(session, 50, 50)
        XCTAssertTrue(session.move(over: nil, in: surface.runtime))
        XCTAssertEqual(surface.log, ["page in", "card in", "card out", "page out"])
        XCTAssertFalse(session.isTaken)
        XCTAssertFalse(session.move(over: nil, in: surface.runtime))
        XCTAssertEqual(surface.log.count, 4)
    }

    func testAViewThatTheHoverBringsUnderThePointerHearsTheDragAtOnce() throws {
        let surface = try DropSurface(fixture("drop-banner")), session = files("/a")
        XCTAssertTrue(surface.hover(session, 50, 50))
        XCTAssertEqual(surface.log, ["card in", "card out", "banner in"])
        XCTAssertEqual(surface.relayouts, 2)
    }

    func testViewsThatKeepSwappingUnderThePointerDoNotHoldTheDragUp() throws {
        let surface = try DropSurface(fixture("drop-swapping")), session = files("/a")
        surface.hover(session, 50, 50)
        XCTAssertEqual(surface.log, ["card", "banner"])
        XCTAssertEqual(surface.looks, 2)
        XCTAssertEqual(surface.relayouts, 2)
        surface.hover(session, 50, 50)
        XCTAssertEqual(surface.log, ["card", "banner", "card", "banner"])
    }

    func testADragWithNothingToOfferIsNotLookedFor() throws {
        let surface = try DropSurface(cards()), session = LoomDropSession(LoomDropContents(kinds: 0))
        XCTAssertFalse(surface.hover(session, 50, 50))
        XCTAssertFalse(surface.drop(session, 50, 50))
        XCTAssertEqual(surface.looks, 0)
        XCTAssertEqual(surface.log, [])
    }

    func testADropGoesToTheInnermostViewThatTakesItAndNotToOneThatOnlyHears() throws {
        let surface = try DropSurface(cards()), session = files("/a")
        XCTAssertTrue(surface.drop(session, 50, 50))
        XCTAssertTrue(surface.drop(session, 150, 50))
        XCTAssertTrue(surface.drop(session, 250, 50))
        XCTAssertFalse(surface.drop(session, 450, 50))
        XCTAssertEqual(surface.log, ["card drop", "page drop", "page drop"])
        XCTAssertTrue(surface.drop(LoomDropSession(LoomDropContents(kinds: DropKinds.text, text: "a")), 250, 50))
        XCTAssertEqual(surface.log.last, "note drop")
    }

    func testAnElementThatCannotTakeTheDropRunsNothing() throws {
        let surface = try DropSurface(cards()), session = files("/a")
        let sign = try XCTUnwrap(surface.element(session, 150, 50)), card = try XCTUnwrap(surface.element(session, 50, 50))
        XCTAssertFalse(session.drop(on: sign, in: surface.runtime))
        XCTAssertFalse(session.drop(on: nil, in: surface.runtime))
        surface.runtime.set("locked", .bool(true))
        surface.updateNow()
        XCTAssertFalse(session.drop(on: card, in: surface.runtime))
        XCTAssertEqual(surface.log, [])
    }

    func testAViewDisabledUnderThePointerLeavesTheDragToItsParent() throws {
        let surface = try DropSurface(cards()), session = files("/a")
        surface.hover(session, 50, 50)
        surface.runtime.set("locked", .bool(true))
        surface.updateNow()
        XCTAssertTrue(surface.hover(session, 50, 50))
        XCTAssertEqual(surface.log, ["page in", "card in", "card out"])
        XCTAssertTrue(surface.drop(session, 50, 50))
        XCTAssertEqual(surface.log.last, "page drop")
    }

    func testOnlyAnAppDocumentSeesTheFilesBeforeTheDrop() throws {
        let source = try fixture("drop-permissions")
        let kinds = Value.list([.string("files"), .string("text")])
        let hidden = Value.list([kinds, .list([]), .string("")])
        let shown = Value.list([kinds, .list([.string("/a"), .string("/b")]), .string("note")])
        for (trust, hovered) in [(LoomTrust.untrusted, hidden), (.user, hidden), (.app, shown)] {
            let surface = try DropSurface(source)
            surface.runtime.trust = trust
            let session = LoomDropSession(LoomDropContents(kinds: DropKinds.files | DropKinds.text, files: ["/a", "/b"], text: "note"))
            surface.hover(session, 50, 50)
            XCTAssertTrue(surface.drop(session, 50, 50))
            XCTAssertEqual(surface.list("seen"), [hovered, shown], "\(trust)")
        }
    }

    func testAHostCanFillInTheFilesOfTheNextDrag() throws {
        let surface = try DropSurface(fixture("drop-late-files")), session = files()
        session.contents = LoomDropContents(kinds: DropKinds.files, files: ["/a"])
        XCTAssertTrue(surface.hover(session, 50, 50))
        XCTAssertTrue(surface.drop(session, 50, 50))
        XCTAssertEqual(surface.list("seen"), [.string("/a")])
    }
}

#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class PortableTableConfigurationTests: XCTestCase {
    private func view(_ source: String) throws -> LoomView {
        LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 100, height: 100), trust: .app)
    }

    private func numbers(_ keys: [Int]) -> Value { .list(keys.map { .int($0) }) }

    func testArgumentsWinAndPaddingFollowsTheEffectiveMargin() throws {
        let view = try view("""
        meta table = ["margin": 0.125, "keep": 1, "padViewport": true]
        Rect()
        """)
        let document = view.runtime.document
        view.configureTable(from: document)
        XCTAssertEqual(view.lazyMargin, 0.125)
        XCTAssertEqual(view.lazyKeep, 1)
        XCTAssertEqual(view.lazyViewportPadding, 0.125)
        view.configureTable(from: document, margin: 0.2, keep: 6)
        XCTAssertEqual(view.lazyMargin, 0.2)
        XCTAssertEqual(view.lazyKeep, 6)
        XCTAssertEqual(view.lazyViewportPadding, 0.2)
    }

    func testPadViewportFalseClearsThePadding() throws {
        let view = try view("""
        meta table = ["margin": 0.125, "padViewport": false]
        Rect()
        """)
        view.configureTable(from: view.runtime.document)
        XCTAssertEqual(view.lazyMargin, 0.125)
        XCTAssertEqual(view.lazyViewportPadding, 0)
    }

    func testDocumentWithoutTableChangesNothing() throws {
        let view = try view("""
        meta structuralAnimation = 2
        meta background = "card"
        meta acceptsFocus = false
        meta lazyMargin = 0.4
        Rect()
        """)
        view.lazyKeep = 3
        view.lazyViewportPadding = 0.1
        view.suppressesRowMotion = true
        view.structuralAnimation = 0.7
        view.backgroundToken = "card"
        view.acceptsFocus = false
        view.configureTable(from: view.runtime.document, margin: 0.2, keep: 9)
        XCTAssertEqual(view.lazyMargin, 0.4)
        XCTAssertEqual(view.lazyKeep, 3)
        XCTAssertEqual(view.lazyViewportPadding, 0.1)
        XCTAssertTrue(view.suppressesRowMotion)
        XCTAssertEqual(view.structuralAnimation, 0.7)
        XCTAssertEqual(view.backgroundToken, "card")
        XCTAssertFalse(view.acceptsFocus)
    }

    func testTableOptionsChangeOnlyWhatPortableReads() throws {
        let view = try view("""
        meta table = ["margin": 0.125, "keep": 1, "padViewport": true, "suppressRowMotion": true,
            "followScroll": true, "aboveNatives": true, "updateOnScroll": false, "prewarmText": false, "liftContent": true]
        Rect()
        """)
        XCTAssertFalse(view.suppressesRowMotion)
        view.configureTable(from: view.runtime.document)
        XCTAssertEqual(view.lazyMargin, 0.125)
        XCTAssertEqual(view.lazyKeep, 1)
        XCTAssertEqual(view.lazyViewportPadding, 0.125)
        XCTAssertTrue(view.suppressesRowMotion)
        XCTAssertTrue(view.surface.session.hostRules.suppressesRowMotion)
        XCTAssertTrue(view.prewarmsListText)
        XCTAssertTrue(view.hostedViewsFollowScroll)
        XCTAssertFalse(view.aboveNativesInScrolls)
        XCTAssertFalse(view.liftsContentOverMedia)
    }

    func testSuppressRowMotionHoldsRowPlacesUnlessMovingRowsIsAsked() throws {
        for suppress in [false, true] {
            let table = suppress ? "meta table = [\"suppressRowMotion\": true]\n" : ""
            let view = try view("""
            \(table)meta structuralAnimation = 0.3
            state rows = [1, 2, 3]
            ScrollView { List(spacing: 0) { for row in rows key row { Rect().frame(width: 50, height: 20).id("row" + str(row)) } } }.frame(height: 100).id("list")
            """)
            view.configureTable(from: view.runtime.document)
            view.updateNow()
            var seen: [LoomAnimatedUpdate] = []
            view.surface.session.onAnimatedUpdate = { seen.append($0) }
            view.runtime.set("rows", numbers([9, 1, 2, 3]))
            view.updateNow()
            let moved = seen.flatMap { $0.places.map(\.element.style.id) }
            if suppress {
                XCTAssertFalse(seen.isEmpty, "\(suppress)")
                XCTAssertFalse(moved.contains("row1"), "\(suppress) \(moved)")
                XCTAssertFalse(moved.contains("row2"), "\(suppress) \(moved)")
                XCTAssertFalse(moved.contains("row3"), "\(suppress) \(moved)")
                view.runtime.set("rows", numbers([8, 9, 1, 2, 3]))
                seen.removeAll()
                view.updateNow(movingRows: 0.3)
                let asked = seen.flatMap { $0.places.map(\.element.style.id) }
                XCTAssertTrue(asked.contains("row1"), "\(suppress) \(asked)")
            } else {
                XCTAssertTrue(moved.contains("row1"), "\(suppress) \(moved)")
                XCTAssertTrue(moved.contains("row2"), "\(suppress) \(moved)")
                XCTAssertTrue(moved.contains("row3"), "\(suppress) \(moved)")
            }
        }
    }
}
#endif

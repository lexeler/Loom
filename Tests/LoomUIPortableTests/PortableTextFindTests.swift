#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableTextFindTests: XCTestCase {
    private static let glyph = CGSize(width: 10, height: 20)

    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            element.textLayout = element
            return CGSize(width: min(maxWidth, CGFloat(element.textRuns.string.utf16.count) * glyph.width), height: glyph.height)
        }

        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private final class Surface: LoomViewSurface {
        let session: LoomLayoutSession
        var inputCaptureHint: String?
        var revealed: Set<ObjectIdentifier> = []
        var highlights: [LoomTextHighlight] = []
        var projections: [LoomTheme] = []

        init(_ request: LoomViewSurfaceRequest) {
            session = LoomLayoutSession(document: request.document, state: request.state, measurer: Measurer(), environment: request.environment,
                                        libraries: request.context.libraries, trust: request.trust, visibleRowsOnly: true)
        }

        func wear(_ theme: LoomTheme) {}
        func report(to view: LoomRuntimeDelegate) { session.runtime.delegate = view }
        func revealsText(of element: Element) -> Bool { revealed.contains(ObjectIdentifier(element)) }
        func highlight(_ highlights: [LoomTextHighlight]) { self.highlights = highlights }

        func textMeasurer(_ theme: LoomTheme) -> TextMeasurer? {
            projections.append(theme)
            return Measurer()
        }

        func placedText(_ element: Element, revealed: Bool, by measurer: TextMeasurer) -> LoomShownText? {
            guard measurer is Measurer, element.textLayout != nil else { return nil }
            let text = element.textRuns, shown = revealed ? [] : text.rich.spoilers
            let glyphs = (0..<text.string.utf16.count).filter { unit in !shown.contains { NSLocationInRange(unit, $0) } }.map { unit in
                LoomShownText.Glyph(range: NSRange(location: unit, length: 1), rect: CGRect(origin: CGPoint(x: CGFloat(unit) * glyph.width, y: 0), size: glyph), line: 0)
            }
            return LoomShownText(string: text.string, glyphs: glyphs)
        }
    }

    override func setUp() { LoomView.makeSurface = { Surface($0) } }
    override func tearDown() { LoomView.makeSurface = nil }

    private func view(_ source: String, height: CGFloat = 100) throws -> LoomView {
        LoomView(document: try LoomCompiler.compile(source, trust: .app), frame: CGRect(x: 0, y: 0, width: 360, height: height), trust: .app, startsSources: false)
    }

    private func surface(of view: LoomView) -> Surface { view.surface as! Surface }

    private func finished(_ view: LoomView, _ query: String) throws -> LoomLazyTextSearch {
        let list = try XCTUnwrap(view.runtime.lazyForEaches.first { $0.layoutParent?.kind == .list })
        let search = try XCTUnwrap(view.makeTextSearch(in: list, query: query))
        while search.status == .searching { search.advance() }
        return search
    }

    private static let rows = """
    state items = range(0, 100)
    state value = "old"
    ScrollView { List(spacing: 0) {
        for i in items key i {
            VStack(alignment: .leading) { Text("row \\(i) Needle \\(value)").id("row_\\(i)") }.frame(height: 32)
        }
    } }.id("scroll")
    """

    func testASearchReadsRowsThatWereNeverBuilt() throws {
        let view = try view(Self.rows), list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let built = list.children.map(ObjectIdentifier.init), count = view.runtime.liveElements
        let search = try XCTUnwrap(view.makeTextSearch(in: list, query: "needle"))
        search.advance(maximumRows: 1)
        XCTAssertEqual(search.processedRows, 1)
        XCTAssertEqual(search.status, .searching)
        while search.status == .searching { search.advance() }
        XCTAssertEqual(search.status, .complete)
        XCTAssertEqual(search.matches.count, 100)
        XCTAssertEqual(view.runtime.liveElements, count)
        XCTAssertEqual(list.children.map(ObjectIdentifier.init), built)
        XCTAssertFalse(view.hasPendingUpdate)
        XCTAssertNil(view.element(id: "row_99"))
    }

    func testAFoundRowIsBuiltAndScrolledIntoView() throws {
        let view = try view(Self.rows), search = try finished(view, "needle")
        for index in [99, 0, 50] {
            let match = try XCTUnwrap(search.reveal(search.matches[index]), "row \(index)")
            let shown = try XCTUnwrap(view.element(id: "row_\(index)")), rects = view.rects(for: match), length = CGFloat("row \(index) ".count)
            XCTAssertEqual(rects, [CGRect(x: length * 10, y: shown.layoutFrameInRoot.minY, width: 60, height: 20)])
            XCTAssertTrue(view.bounds.contains(rects[0]), "\(rects)")
            XCTAssertTrue(search.isCurrent)
        }
        XCTAssertTrue(surface(of: view).session.keptElements.isEmpty)
    }

    func testAMatchInAStripScrollsBothWays() throws {
        let view = try view("""
        ScrollView { List(spacing: 0) {
            for i in range(0, 40) key i {
                VStack(alignment: .leading) {
                    Text("header \\(i)")
                    ScrollView(.horizontal) {
                        HList { for table in [i] key table {
                            ZStack(alignment: .topLeading) { Text("cell target \\(i)").margin(leading: 800) }.frame(width: 1000, height: 40)
                        } }
                    }.frame(height: 40).id("table_\\(i)")
                }
            }
        } }
        """)
        let search = try finished(view, "cell target")
        XCTAssertEqual(search.status, .complete)
        XCTAssertEqual(search.matches.count, 40)
        let match = try XCTUnwrap(search.reveal(search.matches[39]))
        XCTAssertGreaterThan(try XCTUnwrap(view.element(id: "table_39")).scrollOffset.x, 0)
        XCTAssertEqual(view.rects(for: match).map(\.width), [110])
        XCTAssertNotNil(search.reveal(search.matches[0]))
    }

    func testAChangeEndsTheSearch() throws {
        let view = try view(Self.rows)
        let state = try finished(view, "old")
        view.publish("value", "new")
        XCTAssertFalse(state.isCurrent)
        view.updateNow()
        XCTAssertEqual(state.status, .invalidated)
        XCTAssertTrue(state.matches.isEmpty)

        let hidden = try finished(view, "new")
        view.setInteractionHidden(true, id: "row_0")
        XCTAssertFalse(hidden.isCurrent)
        XCTAssertNil(view.makeTextSearch(in: try XCTUnwrap(view.runtime.lazyForEaches.first), query: "new"))
        view.setInteractionHidden(false, id: "row_0")

        let resized = try finished(view, "new")
        view.frame.size.width = 200
        XCTAssertFalse(resized.isCurrent)

        let cancelled = try finished(view, "new")
        cancelled.cancel()
        XCTAssertEqual(cancelled.status, .cancelled)
        XCTAssertEqual(view.activeTextSearches, 0)
    }

    func testAPlaceIsFoundAgainInTheNextSearch() throws {
        let view = try view(Self.rows), first = try finished(view, "needle"), place = try XCTUnwrap(first.location(of: first.matches[41]))
        view.publish("items", .list((0..<90).map { .int($0) }))
        view.updateNow()
        XCTAssertFalse(first.isCurrent)
        let next = try finished(view, "needle")
        XCTAssertEqual(next.matches.count, 90)
        XCTAssertEqual(next.match(at: place), next.matches[41])
    }

    func testASpoilerIsFoundOnlyAfterItWasRevealed() throws {
        let view = try view("""
        ScrollView { List(spacing: 0) { for i in range(0, 3) key i {
            Text(spans: [["text": "before "], ["text": "secret", "spoiler": true]]).id("row_\\(i)")
        } } }
        """)
        let covered = try finished(view, "secret")
        XCTAssertEqual(covered.status, .complete)
        XCTAssertTrue(covered.matches.isEmpty)
        XCTAssertTrue(view.renderedTextSnapshot().matches("secret").isEmpty)
        surface(of: view).revealed = [ObjectIdentifier(try XCTUnwrap(view.element(id: "row_1")))]
        view.spoilersDidChange()
        XCTAssertFalse(covered.isCurrent)
        XCTAssertEqual(try finished(view, "secret").matches.count, 1)
        XCTAssertEqual(view.renderedTextSnapshot().matches("secret").count, 1)
    }

    func testSecretsAndHiddenTextsAreNotRead() throws {
        let view = try view("""
        VStack(alignment: .leading) {
            Text("needle shown")
            Text("needle hidden").hidden(true)
            Text("needle clear").opacity(0)
            Text("").secretText("needle")
            VStack(alignment: .leading) { Text("cut needle") }.frame(width: 70, height: 20).clip()
        }
        """)
        let snapshot = view.renderedTextSnapshot()
        XCTAssertTrue(snapshot.isComplete)
        XCTAssertEqual(snapshot.segments.map(\.text), ["needle shown", "cut nee"])
        XCTAssertTrue(view.isCurrent(snapshot))
        view.updateNow()
        XCTAssertFalse(view.isCurrent(snapshot))
    }

    func testAMovedTextIsFoundWhereItIsDrawn() throws {
        let cut = try view("VStack(alignment: .leading) { VStack(alignment: .leading) { Text(\"needle\").offset(y: 40) }.frame(height: 20).clip() }").renderedTextSnapshot()
        XCTAssertTrue(cut.isComplete)
        XCTAssertTrue(cut.segments.isEmpty)
        let view = try view("VStack(alignment: .leading) { VStack(alignment: .leading) { Text(\"needle\").offset(y: 10).id(\"text\") }.offset(x: 5, y: 30).frame(height: 40).clip() }", height: 200)
        let match = try XCTUnwrap(view.renderedTextSnapshot().matches("needle").first), text = try XCTUnwrap(view.element(id: "text"))
        XCTAssertEqual(view.rects(for: match), [CGRect(x: text.layoutFrameInRoot.minX + 5, y: text.layoutFrameInRoot.minY + 40, width: 60, height: 20)])
    }

    func testAMovedTextIsScrolledIntoView() throws {
        let view = try view("ScrollView { VStack(alignment: .leading, spacing: 0) { Text(\"needle\").offset(y: 200)  Rect().frame(width: 10, height: 600) } }")
        let match = try XCTUnwrap(view.renderedTextSnapshot().matches("needle").first)
        XCTAssertTrue(view.rects(for: match).isEmpty)
        XCTAssertTrue(view.reveal(match))
        XCTAssertEqual(view.rects(for: try XCTUnwrap(view.renderedTextSnapshot().matches("needle").first)).map(\.size), [CGSize(width: 60, height: 20)])
    }

    func testAScrollInsideTheBuiltRowsRaisesTheNotice() throws {
        let view = try view("ScrollView { VStack(alignment: .leading) { Text(\"needle\")  Rect().frame(width: 10, height: 400) } }.id(\"scroll\")")
        var calls = 0
        view.onRenderedTextInvalidated = { calls += 1 }
        let snapshot = view.renderedTextSnapshot()
        view.advanceScrolling()
        XCTAssertTrue(view.isCurrent(snapshot))
        try XCTUnwrap(view.element(id: "scroll")).scrollOffset.y = 4
        view.advanceScrolling()
        XCTAssertFalse(view.isCurrent(snapshot))
        view.advanceScrolling()
        let turn = expectation(description: "the next turn")
        DispatchQueue.main.async { turn.fulfill() }
        wait(for: [turn], timeout: 5)
        XCTAssertEqual(calls, 1)
    }

    func testASearchMeasuresWithItsOwnImages() throws {
        let view = try view(Self.rows), list = try XCTUnwrap(view.runtime.lazyForEaches.first)
        let picture = try XCTUnwrap(LoomBitmap.image([0, 0, 0, 255], width: 1, height: 1, bytesPerRow: 4, space: LoomRasterSpace.sRGB))
        let search = try XCTUnwrap(view.makeTextSearch(in: list, query: "needle", projection: LoomTextFindProjection(image: { $0 == "own" ? picture : nil })))
        search.advance()
        XCTAssertEqual(surface(of: view).projections.count, search.processedRows)
        XCTAssertTrue(surface(of: view).projections.allSatisfy { $0.images?("own") === picture && $0.images?("other") == nil })
    }

    func testMarksBelongToTheirTextAndFollowTheSelection() throws {
        let view = try view("VStack(alignment: .leading, spacing: 0) { Text(\"one two one\").id(\"a\")  Text(\"one\").id(\"b\") }")
        let snapshot = view.renderedTextSnapshot(), matches = snapshot.matches("one"), surface = surface(of: view)
        let color = LoomColor(red: 1, green: 0, blue: 0, alpha: 0.2), selected = LoomColor(red: 1, green: 0, blue: 0, alpha: 0.4)
        XCTAssertEqual(matches.count, 3)
        XCTAssertTrue(view.setFindHighlights(matches, selected: matches[1], color: color, selectedColor: selected))
        XCTAssertEqual(surface.highlights.map(\.element.style.id), ["a", "a", "b"])
        XCTAssertEqual(surface.highlights.map(\.rects), [[CGRect(x: 0, y: 0, width: 30, height: 20)], [CGRect(x: 80, y: 0, width: 30, height: 20)], [CGRect(x: 0, y: 0, width: 30, height: 20)]])
        XCTAssertEqual(surface.highlights.map(\.color), [color, selected, color])
        view.clearFindHighlights()
        XCTAssertTrue(surface.highlights.isEmpty)
        view.updateNow()
        XCTAssertFalse(view.setFindHighlights(matches, color: color, selectedColor: selected))
        XCTAssertTrue(surface.highlights.isEmpty)
    }

    func testTheHostHearsOnceAndOldMarksGoWithItsAnswer() throws {
        let view = try view("VStack { Text(\"one\") }"), surface = surface(of: view), color = LoomColor(red: 1, green: 0, blue: 0, alpha: 1)
        var calls = 0
        view.onRenderedTextInvalidated = { calls += 1 }
        XCTAssertTrue(view.setFindHighlights(view.renderedTextSnapshot().matches("one"), color: color, selectedColor: color))
        view.updateNow()
        view.renderedRowsDidChange()
        XCTAssertEqual(surface.highlights.count, 1)
        let turn = expectation(description: "the next turn")
        DispatchQueue.main.async { turn.fulfill() }
        wait(for: [turn], timeout: 5)
        XCTAssertEqual(calls, 1)
        XCTAssertTrue(surface.highlights.isEmpty)
        view.onRenderedTextInvalidated = nil
        XCTAssertTrue(view.setFindHighlights(view.renderedTextSnapshot().matches("one"), color: color, selectedColor: color))
        view.updateNow()
        XCTAssertTrue(surface.highlights.isEmpty)
    }

    func testMarksSetBeforeTheNoticeStay() throws {
        let view = try view("VStack { Text(\"one\") }"), surface = surface(of: view), color = LoomColor(red: 1, green: 0, blue: 0, alpha: 1)
        var calls = 0
        view.onRenderedTextInvalidated = { calls += 1 }
        XCTAssertTrue(view.setFindHighlights(view.renderedTextSnapshot().matches("one"), color: color, selectedColor: color))
        view.updateNow()
        XCTAssertTrue(view.setFindHighlights(view.renderedTextSnapshot().matches("one"), color: color, selectedColor: color))
        let turn = expectation(description: "the next turn")
        DispatchQueue.main.async { turn.fulfill() }
        wait(for: [turn], timeout: 5)
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(surface.highlights.count, 1)
    }

    func testASurfaceWithoutTextGivesNoWholeResult() throws {
        LoomView.makeSurface = nil
        let view = try view(Self.rows)
        view.updateNow()
        XCTAssertFalse(view.hasPendingUpdate)
        XCTAssertFalse(view.renderedTextSnapshot().isComplete)
        XCTAssertEqual(try finished(view, "needle").status, .incomplete)
    }
}
#endif

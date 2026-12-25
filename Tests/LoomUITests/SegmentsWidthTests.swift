import AppKit
import LoomCore
@testable import LoomCompiler
@testable import LoomTools
@_spi(LoomTools) @testable import LoomUI
import XCTest

final class SegmentsWidthTests: XCTestCase {
    func testThemedCompactSegmentsUseIndividualWidthsAndKeepTheirSelectionSpring() throws {
        let source = """
        state selected = 0
        VStack(alignment: .leading) {
            Segments(titles: ["Auto", "Chat Completions", "Responses"], selected: selected, compact: true).id("styled")
            Segments(titles: ["A", "B"], selected: 0, compact: true, overlapping: true).id("tabs")
        }
        """
        var theme = LoomTheme.dark
        theme.compactSegmentStyle = LoomCompactSegmentStyle(
            height: 26, fontSize: 12, minimumSlotWidth: 62, titleInset: 11, selectionInset: 2, springDuration: 0.35,
            track: .token("surface"), selection: .token("card"), inactiveText: .token("secondary")
        )
        let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: theme, localize: { $0 }),
                            frame: NSRect(x: 0, y: 0, width: 400, height: 150))
        view.updateNow()
        let styled = try XCTUnwrap(view.element(id: "styled"))
        let segments = try XCTUnwrap(styled.renderObject as? SegmentsLayer)
        let tabs = try XCTUnwrap(view.element(id: "tabs"))
        XCTAssertEqual(view.rect(of: tabs).height, 30)
        XCTAssertEqual(view.rect(of: styled).height, 26)
        XCTAssertEqual(segments.slotFrames[0], CGRect(x: 0, y: 0, width: 62, height: 26))
        XCTAssertEqual(segments.selectionLayer.frame, CGRect(x: 2, y: 2, width: 58, height: 22))
        XCTAssertGreaterThan(segments.slotFrames[1].width, segments.slotFrames[2].width)
        XCTAssertEqual(view.rect(of: styled).width, segments.slotFrames[2].maxX)
        XCTAssertEqual(segments.backgroundColor, theme.colors["surface"])
        XCTAssertEqual(segments.selectionLayer.backgroundColor, theme.colors["card"])
        XCTAssertNil(segments.surface?.glass)
        XCTAssertNil(segments.lens.layers)

        let previousColor = try XCTUnwrap(segments.labelLayers[1].contents)
        let segmentBoundary = CGPoint(x: segments.slotFrames[0].maxX + 1, y: 8)
        segments.press(at: segmentBoundary)
        XCTAssertEqual(segments.selectionLayer.frame, segments.slotFrames[1].insetBy(dx: 2, dy: 2))
        XCTAssertFalse((segments.labelLayers[1].contents as AnyObject?) === (previousColor as AnyObject))
        XCTAssertNil(segments.release(at: CGPoint(x: segmentBoundary.x, y: 70)))
        XCTAssertEqual(segments.selectedIndex, 0)

        let originalReduceMotion = LoomSelectionLens.reduceMotion
        defer { LoomSelectionLens.reduceMotion = originalReduceMotion }
        LoomSelectionLens.reduceMotion = { false }
        segments.press(at: segmentBoundary)
        XCTAssertEqual(segments.release(at: segmentBoundary)?.index, 1)
        view.runtime.set("selected", .int(1))
        view.updateNow()
        let spring = try XCTUnwrap(segments.selectionLayer.animation(forKey: "position") as? CASpringAnimation)
        XCTAssertEqual(spring.duration / Double(spring.speed), 0.35, accuracy: 0.0001)

        LoomSelectionLens.reduceMotion = { true }
        view.runtime.set("selected", .int(0))
        view.updateNow()
        XCTAssertNil(segments.selectionLayer.animation(forKey: "position"))

        theme.compactSegmentStyle = LoomCompactSegmentStyle(
            height: 26, fontSize: 12, minimumSlotWidth: 62, titleInset: 11, selectionInset: 2, springDuration: 0.35,
            track: .token("surface"), selection: .token("card"), inactiveText: .token("secondary"), rightToLeft: true
        )
        view.update(theme: LoomUIContext(theme: theme, localize: { $0 }))
        view.updateNow()
        let mirrored = try XCTUnwrap(styled.renderObject as? SegmentsLayer)
        let slots = mirrored.slotFrames
        XCTAssertEqual(slots[0].maxX, mirrored.bounds.width)
        XCTAssertEqual(slots[2].minX, 0)
        mirrored.press(at: CGPoint(x: slots[0].midX, y: 13))
        let point = CGPoint(x: slots[2].midX, y: 13)
        mirrored.drag(to: point)
        XCTAssertEqual(mirrored.release(at: point)?.index, 2)
    }

    func testRightToLeftViewsStartSegmentsAtTheTrailingEdge() throws {
        let source = """
        VStack(alignment: .leading) {
            Segments(titles: ["One", "Two", "Three"], selected: 0).frame(width: 300).id("plain")
            Segments(titles: ["A", "B"], selected: 0, compact: true, overlapping: true).id("tabs")
        }
        """
        func layers(rtl: Bool) throws -> (SegmentsLayer, SegmentsLayer) {
            let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }),
                                frame: NSRect(x: 0, y: 0, width: 400, height: 150))
            if rtl { view.userInterfaceLayoutDirection = .rightToLeft }
            view.updateNow()
            let plain = try XCTUnwrap(view.element(id: "plain")?.renderObject as? SegmentsLayer)
            let tabs = try XCTUnwrap(view.element(id: "tabs")?.renderObject as? SegmentsLayer)
            return (plain, tabs)
        }
        let (ltr, ltrTabs) = try layers(rtl: false)
        let (rtl, rtlTabs) = try layers(rtl: true)
        XCTAssertLessThan(ltr.slotFrames[0].minX, ltr.slotFrames[2].minX)
        XCTAssertEqual(rtl.slotFrames[0].maxX, rtl.bounds.width - ltr.slotFrames[0].minX)
        XCTAssertGreaterThan(rtl.slotFrames[0].minX, rtl.slotFrames[2].minX)
        XCTAssertEqual(rtl.selectionLayer.frame.midX, rtl.bounds.width - ltr.selectionLayer.frame.midX, accuracy: 0.5)
        XCTAssertEqual(rtlTabs.slotFrames[0].maxX, rtlTabs.bounds.width - ltrTabs.slotFrames[0].minX)
        for (index, slot) in rtl.slotFrames.enumerated() {
            let point = CGPoint(x: slot.midX, y: slot.midY)
            rtl.press(at: point)
            XCTAssertEqual(rtl.release(at: point)?.index, index)
        }
    }

    func testDefaultWidthFitsLongTitlesAndKeepsExplicitWidths() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("loom-segments-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        try """
        state t = 0
        VStack(alignment: .leading, spacing: 8) {
            Segments(titles: ["All", "Missed", "Channels"], selected: t).id("long")
            Segments(titles: ["A", "B"], selected: t).id("short")
            Segments(titles: ["All", "Missed", "Channels"], selected: t).fillWidth().id("fill")
            Segments(titles: ["All", "Missed", "Channels"], selected: t).frame(width: 150).id("fixed")
            Segments(titles: ["Themes & Wallpapers", "Zones & Account", "Localization"], selected: t, compact: true).id("wide")
        }
        """.write(to: url.appendingPathComponent("s.loom"), atomically: true, encoding: .utf8)
        try """
        test "widths" {
            expect(element("long").frame.width > 210 && element("long").frame.width < 400)
            expect(element("short").frame.width == 142)
            expect(element("fill").frame.width == 400)
            expect(element("fixed").frame.width == 150)
            expect(element("wide").frame.width == 400)
        }
        """.write(to: url.appendingPathComponent("s.test.loom"), atomically: true, encoding: .utf8)
        let report = try LoomDeveloperTools().test(url.appendingPathComponent("s.loom"))
        XCTAssertEqual(report.passed, 1, "\(report.tests.compactMap(\.error))")
    }

    func testHugeSelectionDoesNotCrashSelectionOrGlassSegments() throws {
        let enabled = LoomMetalGlass.enabled
        defer { LoomMetalGlass.enabled = enabled }
        LoomMetalGlass.enabled = true
        let source = """
        state selected = 0.0
        VStack {
            Segments(titles: ["A", "B"], selected: selected).id("plain")
            Segments(titles: ["A", "B"], selected: selected, glassSize: "regular").id("glass")
        }
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: 120))
        let window = NSWindow(contentRect: view.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.close() }
        view.updateNow()
        view.runtime.set("selected", .double(1e300))
        view.updateNow()
        XCTAssertTrue(view.automationSelect(try XCTUnwrap(view.element(id: "plain")), index: 0))
    }

    func testPickingTheTitleThatIsShownIsNoChange() throws {
        for (value, index, picks) in [(1, 1, ".."), (5, 2, ".."), (-3, 0, ".."), (-1, 0, "0.0.")] {
            let view = LoomView(document: try LoomCompiler.compile("""
            state picks = ""
            Segments(titles: ["All", "Missed", "Out"], selected: \(value)).onChange { picks = picks + "\\(newValue)" }.onTap { picks = picks + "." }.id("tabs")
            """), frame: NSRect(x: 0, y: 0, width: 300, height: 120))
            view.updateNow()
            let segments = try XCTUnwrap(view.element(id: "tabs"))
            XCTAssertTrue(view.segmentActions(for: segments)[index].handler())
            XCTAssertTrue(view.automationSelect(segments, index: index))
            XCTAssertEqual(view.runtime.value(of: "picks"), .string(picks), "\(value)")
        }
    }

    func testANegativeSelectionShowsNoPillAndEverySegmentCanBePicked() throws {
        let source = """
        state tab = -1
        VStack { Segments(titles: ["All", "Missed", "Out"], selected: tab).onChange { tab = newValue }.id("tabs") }
        """
        let view = LoomView(document: try LoomCompiler.compile(source), frame: NSRect(x: 0, y: 0, width: 300, height: 120))
        view.updateNow()
        let segments = try XCTUnwrap(view.element(id: "tabs")?.renderObject as? SegmentsLayer)
        XCTAssertNil(segments.selectedIndex)
        XCTAssertTrue(segments.selectionLayer.isHidden)
        let first = CGPoint(x: segments.slotFrames[0].midX, y: 20)
        segments.press(at: first)
        XCTAssertNil(segments.release(at: CGPoint(x: first.x, y: 90)))
        XCTAssertTrue(segments.selectionLayer.isHidden)
        segments.press(at: first)
        let pick = try XCTUnwrap(segments.release(at: first))
        XCTAssertEqual(pick.index, 0)
        XCTAssertTrue(pick.changed)
        view.runtime.set("tab", .int(2))
        view.updateNow()
        XCTAssertEqual(segments.selectedIndex, 2)
        XCTAssertFalse(segments.selectionLayer.isHidden)
        view.runtime.set("tab", .int(-1))
        view.updateNow()
        XCTAssertNil(segments.selectedIndex)
        XCTAssertTrue(segments.selectionLayer.isHidden)
    }
}

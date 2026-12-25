#if os(Linux) || os(Windows)
import CLoomHost
import LoomCompiler
import LoomCore
@testable import LoomDesktop
import LoomNavigation
import LoomUI
import XCTest

final class HostedPointerTests: XCTestCase {
    private static let plain = "Rect().fill(\"#00ff00\").fillWidth().fillHeight()"
    private static let busy = """
    VStack(spacing: 0) {
        Rect().frame(width: 100, height: 50).onHover { emit("hover", hovering) }.onMenu { emit("menu", x, y) }.cursor("crosshair").tooltip("kid tip")
        Rect().frame(width: 100, height: 50).onTap { emit("tap") }
    }
    """
    private static let row = """
    VStack(spacing: 0) {
        HStack(spacing: 0) { Media("kid").frame(width: 100, height: 100); Rect().frame(width: 300, height: 100) }
            .onHover { emit("hover", hovering) }.onMenu { emit("menu", x, y, rootX, rootY) }.cursor("pointer").tooltip("row tip")
        Rect().frame(width: 400, height: 200)
    }.fillWidth().fillHeight()
    """
    private var stage: DesktopStage!
    private var window: LoomViewWindow!
    private var views: [String: LoomView] = [:]
    private var heard: [String] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        prepareDesktopText()
        DesktopStage.install()
        window = LoomViewWindow(size: CGSize(width: 400, height: 300))
        stage = try DesktopStage(window, title: "Loom")
        stage.show()
    }

    override func tearDown() {
        (Desktop.layers, Desktop.screen, Desktop.back, Desktop.stage) = ([], nil, nil, nil)
        LoomView.makeSurface = nil
        (stage, window, views, heard) = (nil, nil, [:], [])
        super.tearDown()
    }

    @discardableResult
    private func show(_ page: String, _ hosted: [String: String]) throws -> LoomView {
        views = [:]
        for (name, source) in hosted.merging(["page": page], uniquingKeysWith: { $1 }) {
            let view = LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: window.root.bounds, trust: .app)
            view.onEmit = { [weak self] event, values in self?.heard.append(([name, event] + values.map(\.text)).joined(separator: " ")) }
            views[name] = view
        }
        for view in views.values { view.media = { [weak self] element, _ in self?.views[element.style.image].map { LoomViewSlot($0) } } }
        let view = try XCTUnwrap(views["page"])
        window.root.addSubview(view)
        view.updateNow()
        draw(3)
        heard = []
        return view
    }

    private func draw(_ frames: Int = 1, step: Double = 0.1) {
        for _ in 0..<frames {
            _ = RunLoop.main.run(mode: .default, before: .distantPast)
            Desktop.ahead += step
            frame(400, 300, 1, LoomHostClock.now)
        }
    }

    private func move(_ x: Float, _ y: Float) -> [String] {
        heard = []
        mouse(0, x, y, 0, 1, 0)
        draw(2)
        return heard
    }

    private func rightClick(_ x: Float, _ y: Float) -> [String] {
        heard = []
        mouse(1, x, y, 1, 1, 0)
        mouse(2, x, y, 1, 1, 0)
        draw()
        return heard.filter { !$0.contains("hover") }
    }

    private var cursor: UInt32 { stage.screen.pointerCursorKind }

    func testARowKeepsItsHoverOverTheViewItHosts() throws {
        for kid in [Self.plain, "Media(\"deep\").fillWidth().fillHeight()"] {
            try show(Self.row, ["kid": kid, "deep": Self.plain])
            XCTAssertEqual(move(200, 50), ["page hover true"])
            XCTAssertEqual(move(50, 50), [])
            XCTAssertEqual(move(60, 60), [])
            XCTAssertEqual(move(200, 50), [])
            XCTAssertEqual(move(50, 50), [])
            XCTAssertEqual(move(50, 200), ["page hover false"])
            XCTAssertEqual(move(50, 50), ["page hover true"])
            heard = []
            mouse(3, 0, 0, 0, 0, 0)
            draw()
            XCTAssertEqual(heard, ["page hover false"])
            views["page"]?.removeFromSuperview()
        }
    }

    func testTheHostedViewHearsItsOwnHoverToo() throws {
        try show(Self.row, ["kid": Self.busy])
        XCTAssertEqual(move(200, 50), ["page hover true"])
        XCTAssertEqual(move(50, 25), ["kid hover true"])
        XCTAssertEqual(move(50, 75), ["kid hover false"])
        XCTAssertEqual(move(50, 25), ["kid hover true"])
        XCTAssertEqual(move(50, 200).sorted(), ["kid hover false", "page hover false"])
    }

    func testTheCursorOfTheRowStaysOverAViewWithoutOne() throws {
        try show(Self.row, ["kid": Self.busy])
        _ = move(200, 50)
        XCTAssertEqual(cursor, CursorName.kind("pointer"))
        _ = move(50, 75)
        XCTAssertEqual(cursor, CursorName.kind("pointer"))
        _ = move(50, 25)
        XCTAssertEqual(cursor, CursorName.kind("crosshair"))
        _ = move(200, 50)
        XCTAssertEqual(cursor, CursorName.kind("pointer"))
        _ = move(200, 200)
        XCTAssertEqual(cursor, 0)
    }

    func testTheTooltipOfTheRowShowsOverAViewWithoutOne() throws {
        try show(Self.row, ["kid": Self.busy])
        for (x, y, tip) in [(200, 50, "row tip"), (50, 75, "row tip"), (50, 25, "kid tip"), (50, 75, "row tip"), (50, 200, nil)] as [(Float, Float, String?)] {
            _ = move(x, y)
            draw(2, step: 1)
            XCTAssertEqual(stage.screen.tooltip?.text, tip, "\(x) \(y)")
        }
        _ = move(50, 75)
        draw(2, step: 1)
        _ = rightClick(50, 75)
        XCTAssertNil(stage.screen.tooltip)
    }

    func testARightClickTheHostedViewDoesNotUseOpensTheMenuOfTheRow() throws {
        for (kid, levels) in [(Self.plain, 1), (Self.busy, 1), ("Media(\"deep\").fillWidth().fillHeight()", 2)] {
            try show(Self.row, ["kid": kid, "deep": Self.plain])
            XCTAssertEqual(rightClick(50, 75), ["page menu 50 75 50 75"], "\(levels)")
            XCTAssertEqual(rightClick(200, 75), ["page menu 200 75 200 75"])
            XCTAssertEqual(rightClick(50, 200), [])
            views["page"]?.removeFromSuperview()
        }
    }

    func testAHostedViewThatUsesTheRightClickKeepsIt() throws {
        try show(Self.row, ["kid": "Media(\"deep\").fillWidth().fillHeight().onMenu { emit(\"menu\") }", "deep": Self.busy])
        XCTAssertEqual(rightClick(50, 25), ["deep menu 50 25"])
        XCTAssertEqual(rightClick(50, 75), ["kid menu"])
    }

    func testAMenuOfAScrolledAndScaledRowOpensAtThePointer() throws {
        let page = try show("""
        ScrollView { VStack(spacing: 0) { Rect().frame(height: 100); HStack(spacing: 0) { Media("kid").frame(width: 100, height: 100); Rect().frame(width: 100, height: 100) }.onMenu { emit("menu", x, y, rootX, rootY) }.id("row").scale(0.5); Rect().frame(height: 900) } }.frame(width: 200, height: 300).id("page")
        """, ["kid": Self.plain])
        page.frame.origin = CGPoint(x: 40, y: 20)
        draw(2)
        scroll(150, 100, 0, -30, false)
        draw(2)
        let row = try XCTUnwrap(page.element(id: "row")), origin = page.convert(CGPoint.zero, to: nil), offset = try XCTUnwrap(page.element(id: "page")).scrollOffset.y
        XCTAssertEqual(offset, 30)
        let middle = origin.y + 150 - offset, left = origin.x + (page.bounds.width - 200) / 2
        XCTAssertEqual(row.frame.width, 200)
        let x = left + 70, y = middle + 10
        XCTAssertEqual(rightClick(Float(x), Float(y)), ["page menu 40 70 \(Int(x - origin.x)) \(Int(y - origin.y))"])
    }

    func testTheHostsAnswerInTurn() throws {
        try show(Self.row, ["kid": Self.busy, "deep": Self.plain])
        for name in ["kid", "page"] {
            views[name]?.onHostSecondaryPointer = { [weak self] event, point in
                guard event.eventKind == .secondaryDown else { return false }
                self?.heard.append("\(name) host \(Int(point.x)) \(Int(point.y))")
                return false
            }
        }
        XCTAssertEqual(rightClick(50, 25), ["kid host 50 25", "kid menu 50 25"])
        XCTAssertEqual(rightClick(50, 75), ["kid host 50 75", "page host 50 75", "page menu 50 75 50 75"])
        views["page"]?.onHostSecondaryPointer = { _, _ in true }
        XCTAssertEqual(rightClick(50, 25), ["kid host 50 25", "kid menu 50 25"])
        XCTAssertEqual(rightClick(50, 75), ["kid host 50 75"])
    }

    func testAViewCanPassTheRightClickOverTheViewAroundIt() throws {
        try show(Self.row, ["kid": "Media(\"deep\").fillWidth().fillHeight().onMenu { emit(\"menu\") }", "deep": Self.plain])
        XCTAssertEqual(move(50, 50), ["page hover true"])
        XCTAssertEqual(rightClick(50, 50), ["kid menu"])
        views["deep"]?.bypassesLoomParentResponder = true
        XCTAssertEqual(rightClick(50, 50), ["page menu 50 50 50 50"])
        XCTAssertEqual(move(51, 50), [])
    }

    func testAHostedViewThatIsRemovedLeavesNoHoverBehind() throws {
        let page = try show("""
        state shown = true
        on go() { shown = false }
        VStack(spacing: 0) {
            HStack(spacing: 0) { if shown { Media("kid").frame(width: 100, height: 100) }; Rect().frame(width: shown ? 300 : 400, height: 100) }.onHover { emit("hover", hovering) }.cursor("pointer")
            Rect().frame(width: 400, height: 200)
        }.fillWidth().fillHeight()
        """, ["kid": Self.busy])
        XCTAssertEqual(move(50, 25).sorted(), ["kid hover true", "page hover true"])
        XCTAssertEqual(cursor, CursorName.kind("crosshair"))
        heard = []
        _ = page.handle("go", [])
        draw(3)
        XCTAssertEqual(heard, ["kid hover false"])
        XCTAssertEqual(cursor, CursorName.kind("pointer"))
        XCTAssertEqual(move(52, 25), [])
        XCTAssertEqual(move(50, 200), ["page hover false"])
    }

    func testAPageThatIsRemovedEndsTheHoverOfEveryLevel() throws {
        let page = try show(Self.row, ["kid": Self.busy])
        _ = move(50, 25)
        heard = []
        page.removeFromSuperview()
        draw(3)
        XCTAssertEqual(heard.sorted(), ["kid hover false", "page hover false"])
        XCTAssertEqual(cursor, 0)
    }

    func testAViewAboveThePageBlocksWhatIsBelow() throws {
        try show(Self.row, ["kid": Self.busy])
        XCTAssertEqual(move(50, 25).sorted(), ["kid hover true", "page hover true"])
        let sheet = LoomView(document: try LoomCompiler.compile(Self.plain), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 80, height: 80), trust: .app)
        window.root.addSubview(sheet)
        draw(2)
        XCTAssertEqual(move(51, 25).sorted(), ["kid hover false", "page hover false"])
        XCTAssertEqual(cursor, 0)
        XCTAssertEqual(rightClick(50, 25), [])
        XCTAssertEqual(rightClick(50, 75), [])
        XCTAssertEqual(rightClick(90, 90), ["page menu 90 90 90 90"])
        sheet.removeFromSuperview()
        draw(2)
        XCTAssertEqual(rightClick(50, 25), ["kid menu 50 25"])
    }

    func testARaisedCardOfThePageKeepsThePointerFromTheHostedView() throws {
        try show("""
        ZStack { Media("kid").frame(width: 400, height: 300).onHover { emit("hover", hovering) }; Rect().frame(width: 100, height: 100).onTap { emit("card") }.onMenu { emit("card menu") }.cursor("text").aboveNatives() }.frame(width: 400, height: 300)
        """, ["kid": "Rect().fillWidth().fillHeight().onHover { emit(\"hover\", hovering) }.onMenu { emit(\"menu\") }.cursor(\"crosshair\")"])
        XCTAssertEqual(move(20, 20).sorted(), ["kid hover true", "page hover true"])
        XCTAssertEqual(rightClick(20, 20), ["kid menu"])
        XCTAssertTrue(move(200, 150).contains("kid hover false"))
        XCTAssertEqual(cursor, CursorName.kind("text"))
        XCTAssertEqual(rightClick(200, 150), ["page card menu"])
    }

    func testAHostedViewThatDeclinesThePointLeavesEverythingToTheRow() throws {
        try show(Self.row, ["kid": Self.busy])
        views["kid"]?.allowsHitTest = { _ in false }
        XCTAssertEqual(move(50, 25), ["page hover true"])
        XCTAssertEqual(cursor, CursorName.kind("pointer"))
        XCTAssertEqual(rightClick(50, 25), ["page menu 50 25 50 25"])
    }

    private static let tippedKid = "Rect().fillWidth().fillHeight().onTap { emit(\"tap\") }.tooltip(\"kid tip\")"

    private func showList(_ kid: String, first: String? = nil) throws -> Screen {
        let page = try show("""
        ScrollView { VStack(spacing: 0) {
            for i in range(8) key i { HStack(spacing: 0) { Media("kid\\(i)").frame(width: 100, height: 60); Rect().frame(width: 300, height: 60) }.tooltip("row \\(i)") }
        } }.frame(width: 400, height: 300)
        """, Dictionary(uniqueKeysWithValues: (0..<8).map { ("kid\($0)", $0 == 0 ? first ?? kid : kid) }))
        return try XCTUnwrap(page.surface as? Screen)
    }

    private var tips: [String] {
        stage.screen.nestedScreens.compactMap { $0.tooltip?.text }
    }

    func testAReleaseOverAnotherRowShowsOnlyTheTooltipOfItsView() throws {
        _ = try showList(Self.tippedKid)
        _ = move(50, 30)
        draw(3, step: 0.5)
        mouse(1, 50, 30, 0, 1, 0)
        mouse(0, 50, 90, 1, 1, 0)
        mouse(2, 50, 90, 0, 1, 0)
        draw(4, step: 0.5)
        XCTAssertEqual(tips, ["kid tip"])
    }

    func testAWheelOverAViewWithATooltipShowsNoneOfTheRow() throws {
        _ = try showList(Self.tippedKid)
        for (name, view) in views where name != "page" { view.passesThroughNonInteractive = true }
        _ = move(50, 30)
        draw(3, step: 0.5)
        XCTAssertEqual(tips, ["kid tip"])
        _ = LoomDesktop.scroll(50, 30, 0, -20, false)
        for _ in 0..<4 {
            draw(1, step: 0.5)
            XCTAssertFalse(tips.contains { $0.hasPrefix("row") }, "\(tips)")
        }
    }

    func testAViewThatScrollsUnderTheRestingPointerIsHoveredInsteadOfItsRow() throws {
        for glides in [false, true] {
            let page = try showList(Self.tippedKid, first: Self.plain)
            for (name, view) in views where name != "page" { view.passesThroughNonInteractive = true }
            _ = move(50, 30)
            draw(3, step: 0.5)
            XCTAssertEqual(tips, ["row 0"])
            LoomDesktop.scroll(50, 30, 0, glides ? -6 : -40, glides)
            if glides { XCTAssertTrue(stage.screen.glide(CGPoint(x: 50, y: 30), dx: 0, dy: -34)) }
            for _ in 0..<4 {
                draw(1, step: 0.5)
                XCTAssertFalse(tips.contains("row 1"), "\(glides) \(tips)")
            }
            XCTAssertEqual(page.runtime.root.scrollOffset.y, 40, "\(glides)")
            XCTAssertEqual(tips, ["kid tip"], "\(glides)")
            views["page"]?.removeFromSuperview()
            draw(2)
        }
    }

    func testAPressKeepsItsViewWhenTheRowsMoveUnderIt() throws {
        _ = try showList(Self.tippedKid, first: Self.plain + ".onHover { emit(\"hover\", hovering) }.onTap { emit(\"tap\") }")
        for (name, view) in views where name != "page" { view.passesThroughNonInteractive = true }
        XCTAssertEqual(move(50, 30), ["kid0 hover true"])
        mouse(1, 50, 30, 0, 1, 0)
        LoomDesktop.scroll(50, 30, 0, -40, false)
        heard = []
        draw(3)
        XCTAssertEqual(heard, [])
        mouse(2, 50, 30, 0, 1, 0)
        draw(4, step: 0.5)
        XCTAssertEqual(heard.filter { $0.contains("hover") }, ["kid0 hover false"])
        XCTAssertEqual(tips, ["kid tip"])
    }

    func testRowsThatMoveUnderAPressAreNotHoveredUntilItEnds() throws {
        try show("""
        ScrollView { VStack(spacing: 0) {
            for i in range(8) key i { HStack(spacing: 0) { Media("kid\\(i)").frame(width: 100, height: 60); Rect().frame(width: 300, height: 60) }.onHover { emit("hover", i, hovering) }.tooltip("row \\(i)") }
        } }.frame(width: 400, height: 300)
        """, Dictionary(uniqueKeysWithValues: (0..<8).map { ("kid\($0)", Self.plain + ".onTap { emit(\"tap\") }") }))
        for (name, view) in views where name != "page" { view.passesThroughNonInteractive = true }
        XCTAssertEqual(move(50, 30), ["page hover 0 true"])
        mouse(1, 50, 30, 0, 1, 0)
        heard = []
        for step: Float in [-40, -10] {
            LoomDesktop.scroll(50, 30, 0, step, false)
            draw(4, step: 0.5)
            XCTAssertEqual(tips, [])
            XCTAssertEqual(heard, [])
        }
        mouse(2, 50, 30, 0, 1, 0)
        draw(4, step: 0.5)
        XCTAssertEqual(heard.filter { $0.contains("hover") }, ["page hover 0 false", "page hover 1 true"])
        XCTAssertEqual(tips, ["row 1"])
    }

    func testTheTooltipOfARemovedViewIsNotPaintedAgain() throws {
        let page = try show("""
        state shown = true
        on go() { shown = false }
        VStack(spacing: 0) { if shown { Media("kid").frame(width: 100, height: 100) }; Rect().frame(width: 100, height: 100) }.frame(width: 400, height: 300, alignment: .topLeading)
        """, ["kid": "Rect().fillWidth().fillHeight().tooltip(\"kid tip\")"])
        _ = move(50, 50)
        draw(3, step: 0.5)
        XCTAssertEqual(tips, ["kid tip"])
        var frames = 0
        let shown = try picture { frames += 1 }
        let last = frames
        let first = try picture {
            frames -= 1
            if frames == 0 { _ = page.handle("go", []) }
        }
        XCTAssertGreaterThan(last, 0)
        XCTAssertNotEqual(first, shown)
        XCTAssertEqual(first, try picture())
    }

    private static var paint: () -> Void = {}

    private func picture(_ beforeFrame: @escaping () -> Void = {}) throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        Self.paint = {
            beforeFrame()
            self.draw()
        }
        defer {
            Self.paint = {}
            try? FileManager.default.removeItem(at: file)
        }
        XCTAssertTrue(loom_host_capture(file.path, 400, 300, 1, { _, _, _, _ in HostedPointerTests.paint() }, { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
        return try Data(contentsOf: file)
    }

    func testViewsThatNameEachOtherEndThePinch() throws {
        try show("Media(\"kid\").frame(width: 100, height: 100)", ["kid": Self.plain])
        let kid = try XCTUnwrap(views["kid"]), page = try XCTUnwrap(views["page"])
        kid.nextResponder = page
        page.nextResponder = kid
        for (name, view) in views {
            view.onHostMagnify = { [weak self] _ in
                self?.heard.append(name)
                return false
            }
        }
        let point = kid.convert(CGPoint(x: 50, y: 50), to: nil)
        stage.screen.pinch(point, by: 0, .began)
        XCTAssertEqual(Array(heard.prefix(2)), ["kid", "page"])
        XCTAssertLessThanOrEqual(heard.count, 4)
        stage.screen.pinch(point, by: 0, .ended)
        XCTAssertLessThanOrEqual(heard.count, 8)
    }

    func testViewsThatNameEachOtherEndTheTurn() throws {
        try show("Media(\"kid\").frame(width: 100, height: 100)", ["kid": Self.plain])
        let kid = try XCTUnwrap(views["kid"]), page = try XCTUnwrap(views["page"])
        kid.nextResponder = page
        page.nextResponder = kid
        let point = kid.convert(CGPoint(x: 50, y: 50), to: nil)
        for phase in [Screen.Pinch.began, .changed, .ended] { stage.screen.twist(point, by: 1, phase) }
    }

    func testViewsThatNameEachOtherEndTheRightClick() throws {
        try show("Media(\"kid\").frame(width: 100, height: 100)", ["kid": Self.plain])
        let kid = try XCTUnwrap(views["kid"]), page = try XCTUnwrap(views["page"])
        kid.nextResponder = page
        page.nextResponder = kid
        for (name, view) in views {
            view.onHostSecondaryPointer = { [weak self] event, _ in
                if event.eventKind == .secondaryDown { self?.heard.append(name) }
                return false
            }
        }
        let point = kid.convert(CGPoint(x: 50, y: 50), to: nil)
        let asked = rightClick(Float(point.x), Float(point.y))
        XCTAssertEqual(Array(asked.prefix(2)), ["kid", "page"])
        XCTAssertLessThanOrEqual(asked.count, 4)
    }

    func testARightClickOnSelectedTextUnderAHostedViewKeepsTheSelection() throws {
        for kid in ["", "; Media(\"kid\").frame(width: 100, height: 100)"] {
            let view = try show("ZStack(alignment: .topLeading) { Text(\"wonderfulwonderfulwonderful\").fontSize(30).selectable()\(kid) }.frame(width: 400, height: 300, alignment: .topLeading)", ["kid": Self.plain])
            for clicks: UInt32 in [1, 2] {
                mouse(1, 200, 18, 0, clicks, 0)
                mouse(2, 200, 18, 0, clicks, 0)
            }
            draw(2)
            let page = try XCTUnwrap(view.surface as? Screen)
            XCTAssertEqual(page.painter.selection?.selected, "wonderfulwonderfulwonderful")
            _ = rightClick(50, 18)
            XCTAssertEqual(page.painter.selection?.selected, "wonderfulwonderfulwonderful", kid)
            view.removeFromSuperview()
            draw(2)
        }
    }

    func testARightClickAHostedViewUsesEndsTheSelectionOfEveryViewAroundIt() throws {
        let link = "Text(\"[wonderful](https://example.com)\").markdown().fontSize(30).selectable()"
        let around = "ZStack(alignment: .topLeading) { Text(\"wonderfulwonderfulwonderful\").fontSize(30).selectable(); Media(\"kid\").frame(width: 100, height: 100) }.frame(width: 400, height: 300, alignment: .topLeading)"
        for (kid, deep) in [(link, Self.plain), (Self.plain + ".onMenu { emit(\"menu\") }", Self.plain), ("ZStack(alignment: .topLeading) { \(link); Media(\"deep\").frame(width: 100, height: 100) }", Self.plain)] {
            let view = try show(around, ["kid": kid, "deep": deep])
            for clicks: UInt32 in [1, 2] {
                mouse(1, 200, 18, 0, clicks, 0)
                mouse(2, 200, 18, 0, clicks, 0)
            }
            draw(2)
            let page = try XCTUnwrap(view.surface as? Screen), hosted = try XCTUnwrap(views["kid"]?.surface as? Screen)
            XCTAssertEqual(page.painter.selection?.selected, "wonderfulwonderfulwonderful")
            let heard = rightClick(50, 18)
            XCTAssertNil(page.painter.selection, kid)
            XCTAssertEqual(hosted.painter.selection?.selected, kid.contains("example.com") ? "wonderful" : nil, kid)
            XCTAssertEqual(heard, kid.contains("onMenu") ? ["kid menu"] : [])
            mouse(1, 390, 290, 0, 1, 0)
            mouse(2, 390, 290, 0, 1, 0)
            view.removeFromSuperview()
            draw(2)
        }
    }

    func testRowsUnderARestingPointerHearTheirHoverWhileThePageScrolls() throws {
        try show("ScrollView { VStack(spacing: 0) { for i in range(10) { HStack { Media(\"kid\\(i)\").fillWidth().fillHeight() }.fillWidth().frame(height: 100).onHover { emit(\"hover\", i, hovering) } } } }.fillWidth().fillHeight().id(\"page\")",
                 Dictionary(uniqueKeysWithValues: (0..<10).map { ("kid\($0)", Self.plain) }))
        XCTAssertEqual(move(100, 50), ["page hover 0 true"])
        heard = []
        scroll(100, 50, 0, -100, false)
        draw(3)
        XCTAssertEqual(heard, ["page hover 0 false", "page hover 1 true"])
        XCTAssertEqual(move(101, 50), [])
    }

    func testARightClickThePageUsesEndsTheSelectionOfTheHostedView() throws {
        try show("""
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) { Rect().frame(width: 100, height: 60); Text("[wonderful](https://example.com)").markdown().fontSize(30).selectable() }
            Media("kid").frame(width: 100, height: 100)
        }.frame(width: 400, height: 300, alignment: .topLeading)
        """, ["kid": "VStack(alignment: .leading, spacing: 0) { Text(\"hosted\").fontSize(20).selectable(); Rect().frame(width: 100, height: 60) }"])
        for clicks: UInt32 in [1, 2] {
            mouse(1, 20, 12, 0, clicks, 0)
            mouse(2, 20, 12, 0, clicks, 0)
        }
        draw(2)
        let page = try XCTUnwrap(views["page"]?.surface as? Screen), kid = try XCTUnwrap(views["kid"]?.surface as? Screen)
        XCTAssertEqual(kid.painter.selection?.selected, "hosted")
        _ = rightClick(50, 78)
        XCTAssertEqual(page.painter.selection?.selected, "wonderful")
        XCTAssertNil(kid.painter.selection)
    }

    func testAHeldPressChangesNoHoverOfTheRowUntilItEnds() throws {
        try show(Self.row, ["kid": Self.busy])
        _ = move(50, 75)
        heard = []
        mouse(1, 50, 75, 0, 1, 0)
        mouse(0, 50, 200, 1, 1, 0)
        draw()
        XCTAssertEqual(heard, [])
        mouse(2, 50, 200, 0, 1, 0)
        draw()
        XCTAssertEqual(heard, ["page hover false"])
    }

    func testRowsThatChangeUnderARestingPointerAskForNoFrameOfTheirOwn() throws {
        let page = try show("""
        state n = 1
        on go() { n = n + 1 }
        VStack(spacing: 0) {
            HStack(spacing: 0) { Media("kid").frame(width: 100, height: 60); Rect().frame(width: 300, height: 60) }.onHover { emit("hover", hovering) }
            List { for i in range(n) key i { Text("\\(i)").frame(height: 20) } }.frame(width: 400, height: 200)
        }.frame(width: 400, height: 300)
        """, ["kid": Self.plain])
        XCTAssertEqual(move(50, 30), ["page hover true"])
        let screen = try XCTUnwrap(stage.screen), asks = screen.asksForFrame
        defer { screen.asksForFrame = asks }
        var frames = 0
        screen.asksForFrame = { frames += 1 }
        for _ in 0..<5 {
            _ = page.handle("go", [])
            draw(2)
        }
        XCTAssertEqual(frames, 0)
        XCTAssertEqual(heard, ["page hover true"])
    }

    func testARestingPointerOverAHostedViewAsksForNoFrames() throws {
        try show(Self.row, ["kid": Self.plain])
        _ = move(50, 50)
        draw(20, step: 1)
        let screens = [stage.screen] + stage.screen.nestedScreens
        for i in 1...20 {
            mouse(0, 50 + Float(i % 5), 50, 0, 1, 0)
            XCTAssertFalse(screens.contains(where: \.awaitsFrame), "\(i)")
        }
    }
}
#endif

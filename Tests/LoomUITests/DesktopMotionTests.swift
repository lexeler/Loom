import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomNavigation
@testable import LoomUI

@MainActor final class DesktopMotionTests: XCTestCase {
    var windows: [NSWindow] = []
    var savedReduce: (() -> Bool)?

    override func setUp() {
        savedReduce = LoomDrawer.reducesMotion
        LoomDrawer.reducesMotion = { false }
    }

    override func tearDown() {
        if let savedReduce { LoomDrawer.reducesMotion = savedReduce }
        LoomMenuPanel.motion = nil
        LoomNavigationStage.sectionMotion = nil
        windows.forEach { $0.contentView = nil; $0.close() }
        windows = []
    }

    static func easeOutCirc(_ t: Double) -> Double { (1 - (1 - t) * (1 - t)).squareRoot() }

    static func controlPoints(_ timing: CAMediaTimingFunction?) -> [Double] {
        var values: [Double] = []
        for index in 1...2 {
            var point: [Float] = [0, 0]
            timing?.getControlPoint(at: index, values: &point)
            values += point.map(Double.init)
        }
        return values
    }

    static func progress(_ timing: CAMediaTimingFunction?, at x: Double) -> Double {
        let p = controlPoints(timing)
        func curve(_ a: Double, _ b: Double, _ t: Double) -> Double { 3 * (1 - t) * (1 - t) * t * a + 3 * (1 - t) * t * t * b + t * t * t }
        var low = 0.0, high = 1.0
        for _ in 0..<60 {
            let mid = (low + high) / 2
            if curve(p[0], p[2], mid) < x { low = mid } else { high = mid }
        }
        return curve(p[1], p[3], (low + high) / 2)
    }

    private func parent(width: CGFloat = 800) -> NSView {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 500), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 500))
        window.contentView = root
        windows.append(window)
        return root
    }

    func testOpposingSlidesKeepTheSelectionBarEdgesTogether() throws {
        let view = LoomView(document: try LoomCompiler.compile("""
        state selected = false
        ZStack {
            if selected {
                Rect().frame(width: 380, height: 54).background("#112233").transition("slideTop/0.15/easeOutCirc|slideTop/0.15/easeOutCirc").id("selected")
            } else {
                Rect().frame(width: 380, height: 54).background("#334455").transition("|slideBottom/0.15/easeOutCirc").id("normal")
            }
        }.frame(width: 380, height: 54).clip()
        """), frame: CGRect(x: 0, y: 0, width: 380, height: 54))
        parent().addSubview(view)
        view.updateNow()
        let normal = try XCTUnwrap(view.element(id: "normal")?.renderObject as? LoomLayer)
        XCTAssertNil(normal.animation(forKey: "appear"))
        view.runtime.set("selected", .bool(true))
        view.updateNow()
        let selected = try XCTUnwrap(view.element(id: "selected")?.renderObject as? LoomLayer)
        let enter = try XCTUnwrap(selected.animation(forKey: "appear") as? CABasicAnimation)
        let exit = try XCTUnwrap(normal.animation(forKey: "retire") as? CABasicAnimation)
        XCTAssertEqual(enter.duration, 0.15)
        XCTAssertEqual(exit.duration, enter.duration)
        XCTAssertEqual((enter.fromValue as? NSValue)?.pointValue, CGPoint(x: 0, y: -54))
        XCTAssertEqual((exit.toValue as? NSValue)?.pointValue, CGPoint(x: 0, y: 54))
        for frame in 0...18 {
            let t = Double(frame) / 18
            let offset = 54 * Self.progress(enter.timingFunction, at: t)
            XCTAssertEqual(offset, 54 * Self.progress(exit.timingFunction, at: t), accuracy: 0.001)
            XCTAssertEqual(offset, 54 * Self.easeOutCirc(t), accuracy: 0.1)
        }
    }

    func testEaseOutCircDrawerSlidesAndDimsLikeTheDesktopMainMenu() throws {
        let content = LoomView(document: try LoomCompiler.compile("Text(\"Menu\").fillWidth().fillHeight()"), frame: .zero, trust: .user, rendersInitially: false)
        let drawer = LoomDrawer(content: content, motion: .named("easeOutCirc", milliseconds: 200))
        drawer.rightToLeft = false
        drawer.present(in: parent())
        let slide = try XCTUnwrap(content.layer?.animation(forKey: LoomDrawer.slideKey) as? CABasicAnimation)
        let scrim = try XCTUnwrap(drawer.view.layer?.animation(forKey: LoomDrawer.scrimKey) as? CABasicAnimation)
        XCTAssertEqual(slide.duration, 0.2)
        XCTAssertEqual(scrim.duration, 0.2)
        for step in 0...20 {
            let t = Double(step) / 20
            XCTAssertEqual(Self.progress(slide.timingFunction, at: t), Self.easeOutCirc(t), accuracy: 0.002)
            XCTAssertEqual(Self.progress(scrim.timingFunction, at: t), Self.easeOutCirc(t), accuracy: 0.002)
        }
        drawer.dismiss()
        let back = try XCTUnwrap(content.layer?.animation(forKey: LoomDrawer.slideKey) as? CABasicAnimation)
        let fade = try XCTUnwrap(drawer.view.layer?.animation(forKey: LoomDrawer.scrimKey) as? CABasicAnimation)
        XCTAssertEqual(Self.controlPoints(back.timingFunction), [0, 0.55, 0.45, 1], accuracy: 0.0001)
        XCTAssertEqual(Self.controlPoints(fade.timingFunction), [0, 0, 1, 1], accuracy: 0.0001)
    }

    func testUnfoldGrowsTheMenuClipFromThePointerCornerOnPanelAnimationTiming() throws {
        let content = MotionFlippedView(frame: .zero)
        content.wantsLayer = true
        let panel = LoomMenuPanel(content: content, backdrop: .veil, dark: false, fill: CGColor(gray: 1, alpha: 1), cornerRadius: 8)
        panel.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        panel.animateUnfold(anchor: NSPoint(x: 4, y: 94), duration: 0.2)
        let mask = try XCTUnwrap(content.layer?.mask as? CAShapeLayer)
        let unfold = try XCTUnwrap(mask.animation(forKey: "unfold") as? CAKeyframeAnimation)
        let alpha = try XCTUnwrap(panel.layer?.animation(forKey: "bubbleAlpha") as? CAKeyframeAnimation)
        XCTAssertEqual(unfold.duration, 0.2)
        let paths = try XCTUnwrap(unfold.values as? [CGPath])
        let times = try XCTUnwrap(unfold.keyTimes).map(\.doubleValue)
        let opacities = try XCTUnwrap(alpha.values as? [NSNumber]).map(\.doubleValue)
        XCTAssertEqual(paths.count, 25)
        for (index, t) in times.enumerated() {
            let box = paths[index].boundingBox
            let width = 200 * (0.5 + 0.5 * (t < 0.6 ? Self.easeOutCirc(t / 0.6) : 1))
            let height = 100 * (0.3 + 0.7 * (t < 0.9 ? Self.easeOutCirc(t / 0.9) : 1))
            XCTAssertEqual(box.minX, 0, accuracy: 0.001)
            XCTAssertEqual(box.minY, 0, accuracy: 0.001)
            XCTAssertEqual(Double(box.width), width, accuracy: 0.001)
            XCTAssertEqual(Double(box.height), height, accuracy: 0.001)
            XCTAssertEqual(opacities[index], t < 0.3 ? Self.easeOutCirc(t / 0.3) : 1, accuracy: 0.0001)
        }
    }

    func testUnfoldStartsAtTheFarCornerWhenThePointerIsThere() throws {
        let content = MotionFlippedView(frame: .zero)
        content.wantsLayer = true
        let panel = LoomMenuPanel(content: content, backdrop: .veil, dark: false, fill: CGColor(gray: 1, alpha: 1), cornerRadius: 8)
        panel.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        panel.animateUnfold(anchor: NSPoint(x: 196, y: 6), duration: 0.2)
        let unfold = try XCTUnwrap((content.layer?.mask as? CAShapeLayer)?.animation(forKey: "unfold") as? CAKeyframeAnimation)
        let first = try XCTUnwrap((unfold.values as? [CGPath])?.first).boundingBox
        XCTAssertEqual(first.maxX, 200, accuracy: 0.001)
        XCTAssertEqual(first.maxY, 100, accuracy: 0.001)
        XCTAssertEqual(first.width, 100, accuracy: 0.001)
        XCTAssertEqual(first.height, 30, accuracy: 0.001)
    }

    func testUnfoldFromAPointerAboveTheMenuOpensDownwardAndEndsCoveringThePanelBeforeItsLayersAreAttached() throws {
        let content = MotionFlippedView(frame: .zero)
        content.wantsLayer = true
        let panel = LoomMenuPanel(content: content, backdrop: .veil, dark: false, fill: CGColor(gray: 1, alpha: 1), cornerRadius: 8)
        let surface = LoomMenuSurface(panel: panel)
        surface.frame = NSRect(x: 0, y: 0, width: 240, height: 140)
        panel.animateUnfold(anchor: NSPoint(x: 190, y: 96), duration: 0.2)
        let mask = try XCTUnwrap(content.layer?.mask as? CAShapeLayer)
        XCTAssertEqual(mask.frame, CGRect(x: 0, y: 0, width: 200, height: 100))
        let paths = try XCTUnwrap((mask.animation(forKey: "unfold") as? CAKeyframeAnimation)?.values as? [CGPath])
        let first = try XCTUnwrap(paths.first).boundingBox
        XCTAssertEqual(first.minY, 0, accuracy: 0.001)
        XCTAssertEqual(first.maxX, 200, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(paths.last).boundingBox, CGRect(x: 0, y: 0, width: 200, height: 100))
    }

    func testMenuMotionShowsByUnfoldingAndHidesLinearly() {
        XCTAssertEqual(LoomMenuPanel.dismissDuration, LoomMenuPanel.fadeDuration)
        XCTAssertNil(LoomMenuPanel.dismissTiming)
        LoomMenuPanel.motion = LoomMenuMotion(show: 0.2, hide: 0.15)
        XCTAssertEqual(LoomMenuPanel.dismissDuration, 0.15)
        XCTAssertEqual(Self.controlPoints(LoomMenuPanel.dismissTiming), [0, 0, 1, 1], accuracy: 0.0001)
        let content = NSView(frame: .zero)
        content.wantsLayer = true
        let panel = LoomMenuPanel(content: content, backdrop: .veil, dark: false, fill: CGColor(gray: 1, alpha: 1), cornerRadius: 8)
        panel.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        panel.animateShow(anchor: NSPoint(x: 4, y: 6))
        XCTAssertNotNil((content.layer?.mask as? CAShapeLayer)?.animation(forKey: "unfold"))
        XCTAssertNil(panel.layer?.animation(forKey: "bubbleScale"))
    }

    func testDocumentSamplesMoveTheFadeBandAndShadowWithTheClip() throws {
        let plan: Value = .record(["band": .double(0.2), "frames": .list([
            .list([.double(0.4), .double(0.3), .double(0.2), .int(0)]),
            .list([1, 1, 1, 1])
        ])])
        LoomMenuPanel.motion = LoomMenuMotion(show: 0.2, hide: nil, reveal: plan)
        let content = MotionFlippedView(frame: .zero)
        content.wantsLayer = true
        let panel = LoomMenuPanel(content: content, backdrop: .veil, dark: false, fill: CGColor(gray: 1, alpha: 1), cornerRadius: 8)
        panel.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        panel.animateShow(anchor: NSPoint(x: 4, y: 94))
        let layers = try XCTUnwrap(panel.layer?.sublayers)
        let gradient = try XCTUnwrap(layers.compactMap { $0 as? CAGradientLayer }.first)
        let fade = try XCTUnwrap(gradient.animation(forKey: "unfoldFadeEnd") as? CAKeyframeAnimation)
        let points = try XCTUnwrap(fade.values as? [NSValue])
        XCTAssertEqual(points.first?.pointValue.y, 0.2)
        XCTAssertEqual(points.last?.pointValue.y, 1.2)
        let shadow = try XCTUnwrap(layers.compactMap { $0 as? LoomMenuShadowLayer }.first)
        let outline = try XCTUnwrap(shadow.sublayers?.first?.animation(forKey: "unfold") as? CAKeyframeAnimation)
        let paths = try XCTUnwrap(outline.values as? [CGPath])
        XCTAssertEqual(paths.first?.boundingBox.size, CGSize(width: 80, height: 30))
        XCTAssertEqual(paths.last?.boundingBox.size, CGSize(width: 200, height: 100))
        XCTAssertNotNil(shadow.mask?.animation(forKey: "unfold"))
    }

    func testTheBuiltInMenuKeepsTheSpringBubble() {
        let content = NSView(frame: .zero)
        content.wantsLayer = true
        let panel = LoomMenuPanel(content: content, backdrop: .veil, dark: false, fill: CGColor(gray: 1, alpha: 1), cornerRadius: 8)
        panel.frame = NSRect(x: 0, y: 0, width: 200, height: 100)
        panel.animateShow(anchor: NSPoint(x: 4, y: 6))
        XCTAssertNotNil(panel.layer?.animation(forKey: "bubbleScale"))
        XCTAssertNil(content.layer?.mask)
    }

    func testThePanelAboveAMenuSpringsAndFadesIn() throws {
        let window = LoomMenuWindow(over: nil, dark: false), strip = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 40)), frame = NSRect(x: 0, y: 120, width: 200, height: 40)
        let surface = LoomMenuSurface(content: NSView(frame: .zero), style: (.veil, false, CGColor(gray: 1, alpha: 1), 12, true), size: CGSize(width: 200, height: 100), scale: 2)
        windows.append(window)
        window.add(surface)
        window.addTopPanel(strip, frame: frame, inset: 0, below: surface)
        window.showTopPanel(menu: NSRect(x: 0, y: 0, width: 200, height: 140), frame: frame, cursor: NSPoint(x: 150, y: 0))
        let layer = try XCTUnwrap(strip.superview?.layer), spring = try XCTUnwrap(layer.animation(forKey: "transform") as? CASpringAnimation)
        XCTAssertEqual([spring.mass, spring.stiffness, spring.damping], [5, 900, 88])
        XCTAssertEqual(spring.duration / Double(spring.speed), 0.28, accuracy: 1e-6)
        let fade = try XCTUnwrap(layer.animation(forKey: "opacity") as? CABasicAnimation)
        XCTAssertEqual([fade.fromValue as? Double, fade.toValue as? Double, fade.duration], [0.1, 1, 0.2])
        XCTAssertEqual(fade.timingFunction, CAMediaTimingFunction(name: .easeOut))
    }

    func testSectionMotionMovesTheUnderPageByItsShiftOnItsCurve() throws {
        XCTAssertEqual(LoomNavigationStage.retreat(width: 600, fullSlide: false), -200)
        LoomNavigationStage.sectionMotion = LoomSectionMotion(duration: 0.24, timing: LoomEasing.easeOutCirc, shift: 100)
        XCTAssertEqual(LoomNavigationStage.retreat(width: 600, fullSlide: false), -100)
        XCTAssertEqual(LoomNavigationStage.retreat(width: 600, fullSlide: true), -600)
        XCTAssertEqual(LoomNavigationStage.retreat(width: 60, fullSlide: false), -60)
        let page = NSView(frame: NSRect(x: 600, y: 0, width: 600, height: 400))
        page.wantsLayer = true
        LoomNavigationStage.move(page, to: 0, duration: 0.24, timing: LoomEasing.easeOutCirc)
        let key = try XCTUnwrap(page.layer?.animationKeys()?.first)
        let move = try XCTUnwrap(page.layer?.animation(forKey: key) as? CABasicAnimation)
        XCTAssertFalse(move is CASpringAnimation)
        XCTAssertEqual(move.duration, 0.24)
        XCTAssertEqual(Self.controlPoints(move.timingFunction), [0, 0.55, 0.45, 1], accuracy: 0.0001)
    }
}

private final class MotionFlippedView: NSView {
    override var isFlipped: Bool { true }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}

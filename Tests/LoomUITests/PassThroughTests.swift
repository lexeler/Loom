import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

private final class Box: LoomNativeControl {
    let view = NSView()
    var followsAncestorMotion = false
    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class PassThroughTests: LoomUITestCase {
    static let behaviors = [
        "1. Without passesThroughUnpainted a LoomView takes every click in its bounds (unchanged default)",
        "2. With it and a clear background, a point over no painted and no interactive element returns nil from hitTest, so the view below takes the click",
        "3. Painted leaves (rects, text), stacks with a fill, and anything with onTap, onDrag, onDoubleTap, onMenu or a drop handler keep their clicks; scrolls keep theirs so the wheel still scrolls them",
        "4. Hidden and zero-opacity elements, spacers and transparent stacks pass the click through",
        "5. A painted background token (the default `background`) keeps every click",
        "6. Hosted native views keep their own clicks; a Media slot itself never takes one",
        "7. Together with a host-framed Media and an aboveNatives button: the button takes its click over the native, the native takes clicks in its host frame, empty space reaches the view below",
    ]

    private func makeView(_ source: String, media: @escaping LoomNativeControlFactory, configure: (LoomView) -> Void = { _ in }) throws -> (LoomView, NSView, FlippedContainer) {
        let size = NSSize(width: 300, height: 200)
        let doc = try LoomCompiler.compile(source)
        let container = FlippedContainer(frame: NSRect(origin: .zero, size: size))
        let below = NSView(frame: container.bounds)
        container.addSubview(below)
        let view = LoomView(document: try Document(data: doc.encoded()), frame: container.bounds, trust: .app)
        configure(view)
        view.media = media
        container.addSubview(view)
        keepWindow(container, deferred: true)
        view.updateNow()
        CATransaction.flush()
        return (view, below, container)
    }

    private static let shapes = """
    state taps = 0
    ZStack(alignment: .topLeading) {
        Rect().frame(width: 40, height: 40).background("#ff0000").margin(leading: 10, top: 10).id("painted")
        Rect().frame(width: 40, height: 40).color("clear").margin(leading: 60, top: 10).onTap { taps += 1 }.id("tapOnly")
        HStack(spacing: 0) { Spacer() }.frame(width: 100, height: 40).margin(leading: 10, top: 60).id("emptyStack")
        HStack(spacing: 0) { Spacer() }.frame(width: 100, height: 40).margin(leading: 10, top: 110).onDrag { taps += 1 }.id("dragStack")
        Rect().frame(width: 40, height: 40).background("#00ff00").opacity(0).margin(leading: 120, top: 10).id("invisible")
        Media("native").frame(width: 40, height: 40).margin(leading: 170, top: 10)
        Text("Hello").margin(leading: 10, top: 160).id("text")
        ScrollView { VStack(spacing: 0) { Spacer().frame(height: 400) } }.frame(width: 100, height: 60).margin(leading: 180, top: 120).id("scroll")
    }.frame(width: 300, height: 200)
    """

    func testTheDefaultTakesEveryClick() throws {
        let (view, _, container) = try makeView(Self.shapes, media: { _, _ in Box() }, configure: { $0.backgroundToken = "clear" })
        XCTAssertFalse(view.passesThroughUnpainted)
        XCTAssertTrue(hit(container, CGPoint(x: 290, y: 100)) === view, Self.behaviors[0])
        XCTAssertTrue(hit(container, CGPoint(x: 50, y: 80)) === view, Self.behaviors[0])
    }

    func testHitPredicateCanExcludeNativeSubviewsAndFallbackHits() throws {
        let native = Box()
        let (view, below, container) = try makeView(Self.shapes, media: { _, _ in native })
        let point = CGPoint(x: 185, y: 25)
        XCTAssertIdentical(hit(container, point), native.view)
        view.claimsUnhandledHit = { _ in true }
        var allowed = false
        view.allowsHitTest = { local in
            XCTAssertEqual(local, point)
            return allowed
        }
        XCTAssertIdentical(hit(container, point), below)
        allowed = true
        XCTAssertIdentical(hit(container, point), native.view)
    }

    func testHostCanFilterTheResolvedNativeHitWithoutChangingTheDefault() throws {
        let native = Box()
        let (view, below, container) = try makeView(Self.shapes, media: { _, _ in native })
        let overNative = CGPoint(x: 185, y: 25)
        XCTAssertIdentical(hit(container, overNative), native.view)

        var routesNative = false
        view.hostHitTest = { point, fallback in
            XCTAssertEqual(point, overNative)
            let result = fallback()
            XCTAssertIdentical(result, native.view)
            return routesNative ? view : nil
        }
        XCTAssertIdentical(hit(container, overNative), below)
        routesNative = true
        XCTAssertIdentical(hit(container, overNative), view)

        view.hostHitTest = nil
        XCTAssertIdentical(hit(container, overNative), native.view)
    }

    func testOwnerCanInterceptNativeWheelInputAndKeepClickHits() throws {
        let native = Box()
        let (view, _, container) = try makeView(Self.shapes, media: { _, _ in native })
        let point = CGPoint(x: 185, y: 25)
        var routeWheel = false
        view.claimsHitBeforeSubviews = { _ in routeWheel }
        XCTAssertIdentical(hit(container, point), native.view)
        routeWheel = true
        XCTAssertIdentical(hit(container, point), view)

        var wheels = 0
        view.onHostScrollWheel = { _ in
            wheels += 1
            return true
        }
        view.scrollWheel(with: wheel(dx: 10))
        XCTAssertEqual(wheels, 1)
    }

    func testHostedSelectionUsesOwnerCopyAndClearActions() throws {
        let (view, _, _) = try makeView("Rect().fillWidth().fillHeight()", media: { _, _ in nil })
        let copy = NSSelectorFromString("copy:")
        XCTAssertFalse(view.responds(to: copy))
        var copies = 0
        var clears = 0
        view.hostedTextSelection = LoomHostedTextSelection(hasSelection: { true }, copy: { copies += 1 }, clear: { clears += 1 })
        XCTAssertTrue(view.responds(to: copy))
        XCTAssertTrue(view.tryToPerform(copy, with: nil))
        XCTAssertEqual(copies, 1)
        _ = view.resignFirstResponder()
        XCTAssertEqual(clears, 1)
    }

    func testUnpaintedPointsPassThrough() throws {
        var native: Box?
        let (view, below, container) = try makeView(Self.shapes, media: { _, _ in
            let b = Box()
            native = b
            return b
        }, configure: {
            $0.backgroundToken = "clear"
            $0.passesThroughUnpainted = true
        })
        XCTAssertTrue(hit(container, CGPoint(x: 30, y: 30)) === view, Self.behaviors[2])
        XCTAssertTrue(hit(container, CGPoint(x: 80, y: 30)) === view, Self.behaviors[2])
        XCTAssertTrue(hit(container, CGPoint(x: 50, y: 130)) === view, Self.behaviors[2])
        XCTAssertTrue(hit(container, CGPoint(x: 15, y: 165)) === view, Self.behaviors[2])
        XCTAssertTrue(hit(container, CGPoint(x: 200, y: 150)) === view, Self.behaviors[2])
        XCTAssertTrue(hit(container, CGPoint(x: 50, y: 80)) === below, Self.behaviors[3])
        XCTAssertTrue(hit(container, CGPoint(x: 140, y: 30)) === below, Self.behaviors[3])
        XCTAssertTrue(hit(container, CGPoint(x: 290, y: 100)) === below, Self.behaviors[1])
        XCTAssertTrue(hit(container, CGPoint(x: 190, y: 30)) === native?.view, Self.behaviors[5])
        XCTAssertTrue(view.takesClick(at: CGPoint(x: 30, y: 30)))
        XCTAssertFalse(view.takesClick(at: CGPoint(x: 290, y: 100)))
    }

    func testInteractionOnlyOverlayRoutesNativeMediaThroughItsLoomTarget() throws {
        let (view, below, container) = try makeView("""
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 40, height: 40).background("#FF0000").margin(leading: 10, top: 10)
            Media("unclaimed").frame(width: 40, height: 40).margin(leading: 60, top: 10)
            ZStack {
                Media("claimed").frame(width: 40, height: 40)
            }.frame(width: 40, height: 40).margin(leading: 120, top: 10).onTap { emit("tap") }
        }.frame(width: 300, height: 200)
        """, media: { _, _ in Box() }, configure: {
            $0.passesThroughNonInteractive = true
        })

        XCTAssertTrue(hit(container, CGPoint(x: 30, y: 30)) === below)
        XCTAssertTrue(hit(container, CGPoint(x: 80, y: 30)) === below)
        XCTAssertTrue(hit(container, CGPoint(x: 140, y: 30)) === view)
        XCTAssertTrue(hit(container, CGPoint(x: 28, y: 178)) === below)
    }

    func testDirectOverlayCanForwardUnhandledEventsPastItsLoomParent() throws {
        let document = try LoomCompiler.compile("Rect()")
        let owner = NSView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        let parent = LoomView(document: document, frame: owner.bounds)
        let overlay = LoomView(document: document, frame: owner.bounds)
        owner.addSubview(parent)
        parent.addSubview(overlay)

        XCTAssertTrue(overlay.nextResponder === parent)
        overlay.bypassesLoomParentResponder = true
        XCTAssertTrue(overlay.nextResponder === owner)
        overlay.bypassesLoomParentResponder = false
        XCTAssertTrue(overlay.nextResponder === parent)
    }

    func testPointerTrackingRectanglesReplaceOnlyTheOwnedAreas() throws {
        let (view, _, _) = try makeView(Self.shapes, media: { _, _ in Box() })
        let unrelated = NSTrackingArea(rect: CGRect(x: 0, y: 10, width: 9, height: 8), options: [.mouseMoved, .activeInKeyWindow], owner: self, userInfo: nil)
        view.addTrackingArea(unrelated)
        func owned() -> [NSTrackingArea] {
            view.trackingAreas.filter { ($0.owner as AnyObject?) === view }
        }
        view.updateTrackingAreas()
        XCTAssertEqual(owned().count, 1)
        XCTAssertTrue(owned()[0].options.contains(.inVisibleRect))

        let rects = [CGRect(x: 10, y: 20, width: 30, height: 40), CGRect(x: 70, y: 80, width: 20, height: 20)]
        view.pointerTrackingRects = rects
        view.updateTrackingAreas()
        XCTAssertEqual(owned().map(\.rect), rects)
        XCTAssertTrue(owned().allSatisfy { !$0.options.contains(.inVisibleRect) && $0.options.contains(.activeInKeyWindow) })
        view.pointerTrackingRects = []
        XCTAssertTrue(owned().isEmpty)
        XCTAssertTrue(view.trackingAreas.contains { $0 === unrelated })
        view.pointerTrackingRects = nil
        XCTAssertEqual(owned().count, 1)
        XCTAssertTrue(owned()[0].options.contains(.inVisibleRect))
    }

    func testNestedButtonPressAlsoAnimatesMediaWithinThePanel() throws {
        let (view, _, _) = try makeView("""
        state tapped = ""
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Media("thumb").frame(width: 20, height: 20).margin(leading: 8, top: 10).id("thumb")
                Rect().frame(width: 40, height: 25).margin(leading: 90, top: 12).pressScale(1.03).onTap { tapped = "action" }.id("action")
            }.frame(width: 150, height: 50).margin(leading: 20, top: 20).pressScale(1.03).onTap { tapped = "body" }.id("panel")
            Media("outside").frame(width: 20, height: 20).margin(leading: 200, top: 30).id("outside")
        }.frame(width: 300, height: 200)
        """, media: { _, _ in
            let box = Box()
            box.followsAncestorMotion = true
            box.view.wantsLayer = true
            return box
        }, configure: { $0.passesThroughNonInteractive = true })

        let panel = view.rect(of: try XCTUnwrap(view.element(id: "panel")))
        let action = try XCTUnwrap(view.element(id: "action"))
        let actionFrame = view.rect(of: action)
        let actionLayer = try XCTUnwrap(action.renderObject as? CALayer)
        let media = try XCTUnwrap(view.nativeView(for: try XCTUnwrap(view.element(id: "thumb")))?.layer)
        let outside = try XCTUnwrap(view.nativeView(for: try XCTUnwrap(view.element(id: "outside")))?.layer)
        let key = LoomHostedSubviewPress.animationKey
        view.hostedSubviewPressRegions = [LoomHostedSubviewPressRegion(rect: panel, scale: 1.03)]
        let actionPoint = CGPoint(x: actionFrame.midX, y: actionFrame.midY)
        let bodyPoint = CGPoint(x: panel.minX + 45, y: panel.midY)
        let outsidePoint = CGPoint(x: panel.maxX + 2, y: panel.maxY + 2)
        view.mouseDown(with: event(view, .leftMouseDown, actionPoint))
        let spring = try XCTUnwrap(media.animation(forKey: key) as? CASpringAnimation)
        let target = try XCTUnwrap((spring.toValue as? NSValue)?.caTransform3DValue)
        let center = view.convertToLayer(CGPoint(x: panel.midX, y: panel.midY))
        XCTAssertEqual(target.m11, 1.03, accuracy: 0.0001)
        XCTAssertEqual(target.m41, (center.x - media.position.x) * (1 - 1.03), accuracy: 0.0001)
        XCTAssertEqual(target.m42, (center.y - media.position.y) * (1 - 1.03), accuracy: 0.0001)
        XCTAssertEqual(spring.duration / Double(spring.speed), 0.3, accuracy: 0.0001)
        XCTAssertEqual(spring.keyPath, "transform")
        XCTAssertFalse(spring.isAdditive)
        XCTAssertFalse(spring.isRemovedOnCompletion)
        XCTAssertEqual(actionLayer.animation(forKey: LoomView.pressScaleKey)?.isRemovedOnCompletion, false)
        XCTAssertNil(media.animation(forKey: LoomView.pressFollowKey))
        XCTAssertNil(outside.animation(forKey: key))

        view.mouseDragged(with: event(view, .leftMouseDragged, bodyPoint))
        XCTAssertEqual(media.animation(forKey: key)?.isRemovedOnCompletion, false)
        XCTAssertEqual(actionLayer.animation(forKey: LoomView.pressScaleKey)?.isRemovedOnCompletion, true)
        view.mouseDragged(with: event(view, .leftMouseDragged, outsidePoint))
        XCTAssertEqual(media.animation(forKey: key)?.isRemovedOnCompletion, true)
        view.mouseDragged(with: event(view, .leftMouseDragged, actionPoint))
        XCTAssertEqual(media.animation(forKey: key)?.isRemovedOnCompletion, false)
        view.mouseUp(with: event(view, .leftMouseUp, actionPoint))
        XCTAssertEqual(media.animation(forKey: key)?.isRemovedOnCompletion, true)

        view.mouseDown(with: event(view, .leftMouseDown, actionPoint))
        view.mouseUp(with: event(view, .leftMouseUp, actionPoint))
        XCTAssertEqual(view.runtime.value(of: "tapped"), .string("action"))
        view.mouseDown(with: event(view, .leftMouseDown, bodyPoint))
        XCTAssertEqual((media.animation(forKey: LoomView.pressFollowKey) as? CABasicAnimation)?.isAdditive, true)
        XCTAssertEqual((media.animation(forKey: key) as? CABasicAnimation)?.isAdditive, false)
        view.mouseUp(with: event(view, .leftMouseUp, bodyPoint))
        XCTAssertEqual(view.runtime.value(of: "tapped"), .string("body"))
    }

    func testAPaintedBackgroundKeepsEveryClick() throws {
        let (view, _, container) = try makeView(Self.shapes, media: { _, _ in Box() }, configure: { $0.passesThroughUnpainted = true })
        XCTAssertTrue(hit(container, CGPoint(x: 290, y: 100)) === view, Self.behaviors[4])
        view.backgroundToken = "clear"
        XCTAssertFalse(hit(container, CGPoint(x: 290, y: 100)) === view, Self.behaviors[4])
    }

    func testAHostFramedNativeUnderAnAboveNativesButton() throws {
        try checkHostFramedNativeUnderAnAboveNativesButton(follows: false)
    }

    func testTheSameOnAPageWhoseHostedViewsFollowScrollNeedsNoScrollSwitch() throws {
        try checkHostFramedNativeUnderAnAboveNativesButton(follows: true)
    }

    private func checkHostFramedNativeUnderAnAboveNativesButton(follows: Bool) throws {
        let avatar = FramedBox()
        let (view, below, container) = try makeView("""
        state taps = 0
        ZStack(alignment: .topLeading) {
            Media("avatar").frame(width: 100, height: 100).margin(leading: 100, top: 50)
            Rect().frame(width: 40, height: 24).background("#000000").cornerRadius(12)
                .margin(leading: 130, top: 120).onTap { taps += 1 }.aboveNatives().id("edit")
        }.frame(width: 300, height: 200)
        """, media: { _, _ in avatar }, configure: {
            $0.hostedViewsFollowScroll = follows
            $0.backgroundToken = "clear"
            $0.passesThroughUnpainted = true
        })
        XCTAssertFalse(view.aboveNativesInScrolls, Self.behaviors[6])
        XCTAssertEqual(avatar.slots, [NSRect(x: 100, y: 50, width: 100, height: 100)], Self.behaviors[6])
        avatar.view.frame = NSRect(x: 90, y: 40, width: 120, height: 120)
        view.updateNow()
        XCTAssertEqual(avatar.view.frame, NSRect(x: 90, y: 40, width: 120, height: 120), Self.behaviors[6])
        XCTAssertNotNil(view.raisedView, Self.behaviors[6])
        XCTAssertTrue(view.subviews.last === view.raisedView, Self.behaviors[6])

        XCTAssertTrue(hit(container, CGPoint(x: 150, y: 132)) === view, Self.behaviors[6])
        XCTAssertTrue(hit(container, CGPoint(x: 95, y: 45)) === avatar.view, Self.behaviors[6])
        XCTAssertTrue(hit(container, CGPoint(x: 150, y: 80)) === avatar.view, Self.behaviors[6])
        XCTAssertTrue(hit(container, CGPoint(x: 20, y: 20)) === below, Self.behaviors[6])
        XCTAssertTrue(hit(container, CGPoint(x: 250, y: 180)) === below, Self.behaviors[6])

        view.mouseDown(with: event(view, .leftMouseDown, CGPoint(x: 150, y: 132)))
        view.mouseUp(with: event(view, .leftMouseUp, CGPoint(x: 150, y: 132)))
        XCTAssertEqual(view.runtime.value(of: "taps")?.asInt, 1, Self.behaviors[6])
    }

    func testARoundedClipMatchesTheOutlineCoreGraphicsDraws() {
        for (rect, radius) in [(CGRect(x: 10, y: 20, width: 100, height: 60), 20), (CGRect(x: 0, y: 0, width: 40, height: 40), 20), (CGRect(x: -5.5, y: 3.25, width: 31, height: 80), 8)] as [(CGRect, CGFloat)] {
            let outline = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
            for x in stride(from: rect.minX - 2.05, to: rect.maxX + 3, by: 0.71) {
                for y in stride(from: rect.minY - 2.05, to: rect.maxY + 3, by: 0.71) {
                    let near = [-0.01, 0.01].flatMap { dx in [-0.01, 0.01].map { outline.contains(CGPoint(x: x + dx, y: y + $0)) } }
                    guard let inside = near.first, near.allSatisfy({ $0 == inside }) else { continue }
                    XCTAssertEqual(LoomHitClip.contains(CGPoint(x: x, y: y), in: rect, radius: radius), inside, "\(x), \(y) in \(rect)")
                }
            }
        }
    }
}

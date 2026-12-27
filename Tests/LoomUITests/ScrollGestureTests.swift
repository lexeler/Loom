import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class ScrollGestureTests: LoomUITestCase {
    private func handlerView() throws -> LoomView {
        try hostedView("""
        state total = 0.0
        state phases = ""
        state momentums = 0
        state sx = -1.0
        state sy = -1.0
        state stamp = 0.0
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50)
                .onScroll {
                    total = total + dy
                    phases = phases + phase + ","
                    if momentum { momentums += 1 }
                    sx = x
                    sy = y
                    stamp = t
                }
                .id("target")
            Rect().frame(width: 80, height: 60).margin(leading: 250, top: 50).id("plain")
        }
        """)
    }

    private func text(_ view: LoomView, _ name: String) -> String {
        if case let .string(s)? = view.runtime.value(of: name) { return s }
        return ""
    }

    private let inside = CGPoint(x: 130, y: 70)
    private let outside = CGPoint(x: 5, y: 5)

    private func scroll(_ view: LoomView, _ p: CGPoint, _ phase: LoomEventPhase, momentum: LoomEventPhase = [], dy: CGFloat = 1, t: TimeInterval = 1) -> Bool {
        view.gestureScroll(at: p, phase: phase, momentum: momentum, dx: 0, dy: dy, timestamp: t)
    }

    func testAGestureLatchesItsTargetAtBeganAndReportsEveryPhase() throws {
        let view = try handlerView()
        XCTAssertTrue(scroll(view, inside, .began, dy: 2, t: 10))
        XCTAssertTrue(scroll(view, outside, .changed, dy: 3, t: 11))
        XCTAssertTrue(scroll(view, outside, .ended, dy: 4, t: 12))
        XCTAssertEqual(text(view, "phases"), "began,changed,ended,")
        XCTAssertEqual(number(view, "total"), 9, accuracy: 0.0001)
        XCTAssertEqual(number(view, "stamp"), 12, accuracy: 0.0001)
        XCTAssertNil(view.gestures.scroll.target)
    }

    func testThePointerIsReportedInTheElement() throws {
        let view = try handlerView()
        XCTAssertTrue(scroll(view, inside, .began))
        XCTAssertEqual(number(view, "sx"), 30, accuracy: 0.0001)
        XCTAssertEqual(number(view, "sy"), 20, accuracy: 0.0001)
    }

    func testMomentumFollowsAnEndedGestureUntilItEnds() throws {
        let view = try handlerView()
        XCTAssertTrue(scroll(view, inside, .began))
        XCTAssertTrue(scroll(view, inside, .ended))
        XCTAssertTrue(scroll(view, outside, [], momentum: .began))
        XCTAssertTrue(scroll(view, outside, [], momentum: .changed))
        XCTAssertTrue(scroll(view, outside, [], momentum: .ended))
        XCTAssertFalse(scroll(view, outside, [], momentum: .changed))
        XCTAssertEqual(number(view, "momentums"), 3, accuracy: 0.0001)
        XCTAssertEqual(text(view, "phases"), "began,ended,,,,")
    }

    func testMomentumPhaseNamesEachInertialEvent() throws {
        let view = try hostedView("""
        state names = ""
        Rect().frame(width: 400, height: 300).onScroll { names = names + momentumPhase + "," }
        """)
        XCTAssertTrue(scroll(view, inside, .began))
        XCTAssertTrue(scroll(view, inside, .ended))
        XCTAssertTrue(scroll(view, inside, [], momentum: .began))
        XCTAssertTrue(scroll(view, inside, [], momentum: .changed))
        XCTAssertTrue(scroll(view, inside, [], momentum: .ended))
        XCTAssertEqual(text(view, "names"), ",,began,changed,ended,")
    }

    func testKeyHandlerHearsAutoRepeat() throws {
        let view = try hostedView("""
        state steps = 0
        on key(name, modifiers, repeated) { if !repeated { steps += 1 } }
        Rect().frame(width: 400, height: 300)
        """)
        view.routesKeys = true
        for repeated in [false, true, true, false] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: "\u{F703}", charactersIgnoringModifiers: "\u{F703}", isARepeat: repeated, keyCode: 124))
            view.keyDown(with: event)
        }
        XCTAssertEqual(number(view, "steps"), 2, accuracy: 0.0001)
    }

    func testHSBMixWalksTheShorterHueArcInGenericRGB() throws {
        let theme = LoomTheme.light
        let from = try XCTUnwrap(theme.resolve(.rgba(0x3390ecff)))
        let to = try XCTUnwrap(theme.resolve(.rgba(0xff3b30ff)))
        let ref = try XCTUnwrap(ColorRef(string: "mixhsb(#3390ec,#ff3b30,0.37)"))
        let mixed = try XCTUnwrap(theme.resolve(ref))
        let start = try XCTUnwrap(NSColor(cgColor: from)?.usingColorSpace(.sRGB))
        let end = try XCTUnwrap(NSColor(cgColor: to)?.usingColorSpace(.sRGB))
        var hue = end.hueComponent - start.hueComponent
        if hue > 0.5 { hue -= 1 }
        if hue < -0.5 { hue += 1 }
        let expected = NSColor(calibratedHue: (start.hueComponent + hue * 0.37 + 1).truncatingRemainder(dividingBy: 1),
            saturation: start.saturationComponent + (end.saturationComponent - start.saturationComponent) * 0.37,
            brightness: start.brightnessComponent + (end.brightnessComponent - start.brightnessComponent) * 0.37, alpha: 1).cgColor
        XCTAssertEqual(mixed.colorSpace?.name, expected.colorSpace?.name)
        for (a, b) in zip(try XCTUnwrap(mixed.components), try XCTUnwrap(expected.components)) {
            XCTAssertEqual(a, b, accuracy: 0.000001)
        }
        XCTAssertEqual(ref.string, "mixhsb(#3390ecff,#ff3b30ff,0.37)")
        XCTAssertEqual(ColorRef.mixedGenericRGB(.token("accent"), .token("redUI"), 0, hsb: true), .token("accent"))
    }

    func testACancelledGestureHasNoMomentumAndANewGestureDropsOldMomentum() throws {
        let view = try handlerView()
        XCTAssertTrue(scroll(view, inside, .began))
        XCTAssertTrue(scroll(view, inside, .cancelled))
        XCTAssertFalse(scroll(view, inside, [], momentum: .began))
        XCTAssertTrue(scroll(view, inside, .began))
        XCTAssertTrue(scroll(view, inside, .ended))
        XCTAssertTrue(scroll(view, inside, .began))
        XCTAssertFalse(scroll(view, outside, [], momentum: .changed))
    }

    func testAGestureThatBeganOutsideIsNotHandledAndMomentumIsNotClaimed() throws {
        let view = try handlerView()
        XCTAssertFalse(scroll(view, CGPoint(x: 270, y: 70), .began))
        XCTAssertFalse(scroll(view, inside, .changed))
        XCTAssertFalse(scroll(view, inside, .ended))
        XCTAssertFalse(scroll(view, inside, [], momentum: .began))
        XCTAssertEqual(text(view, "phases"), "")
    }

    func testAPlainWheelHitTestsEveryEvent() throws {
        let view = try handlerView()
        XCTAssertTrue(scroll(view, inside, []))
        XCTAssertFalse(scroll(view, outside, []))
        XCTAssertTrue(scroll(view, inside, []))
        XCTAssertEqual(text(view, "phases"), ",,")
        XCTAssertEqual(number(view, "total"), 2, accuracy: 0.0001)
    }

    func testDocumentsWithoutOnScrollNeverClaimEventsAndScrollViewsStillScroll() throws {
        let view = try hostedView("""
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 300, height: 1000).fill("#3366cc")
            }
        }.frame(width: 300, height: 200)
        """)
        XCTAssertFalse(view.runtime.scrollHandlers)
        XCTAssertFalse(scroll(view, CGPoint(x: 100, y: 100), .began))
        XCTAssertFalse(view.gestures.scroll.isResolved)
        view.scrollWheel(with: try gesture(0, phase: 1), at: CGPoint(x: 100, y: 100))
        view.scrollWheel(with: try gesture(-40), at: CGPoint(x: 100, y: 100))
        view.layerScrollMotion.flush()
        XCTAssertNotEqual(view.firstScroll()?.scrollOffset.y ?? 0, 0)
    }

    func testMomentumIsSwallowedUntilItEndsEvenWhenTheTargetIsGone() throws {
        let view = try hostedView("""
        state shown = true
        state hits = 0
        ZStack(alignment: .topLeading) {
            if shown {
                Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50).onScroll { hits += 1 }.id("target")
            }
        }
        """)
        XCTAssertTrue(scroll(view, inside, .began))
        XCTAssertTrue(scroll(view, inside, .ended))
        view.runtime.set("shown", .bool(false))
        view.updateNow()
        XCTAssertTrue(scroll(view, outside, [], momentum: .began))
        XCTAssertTrue(scroll(view, outside, [], momentum: .changed))
        XCTAssertTrue(scroll(view, outside, [], momentum: .ended))
        XCTAssertFalse(scroll(view, outside, [], momentum: .changed))
        XCTAssertFalse(view.gestures.scroll.claimsMomentum)
    }

    func testLeavingTheWindowCancelsALiveGestureAndResetsTheLatches() throws {
        let view = try handlerView()
        XCTAssertTrue(scroll(view, inside, .began))
        view.gestures.magnifyResolved = true
        view.gestures.rotateResolved = true
        let window = try XCTUnwrap(view.window)
        window.contentView = nil
        XCTAssertEqual(text(view, "phases"), "began,cancelled,")
        XCTAssertFalse(view.gestures.scroll.isResolved)
        XCTAssertNil(view.gestures.scroll.target)
        XCTAssertFalse(view.gestures.magnifyResolved)
        XCTAssertFalse(view.gestures.rotateResolved)
        window.contentView = view
        XCTAssertFalse(scroll(view, outside, [], momentum: .began))
    }

    func testPreciseAndModifiersReachTheHandler() throws {
        let view = try hostedView("""
        state precisely = -1
        state shifted = -1
        ZStack(alignment: .topLeading) {
            Rect().frame(width: 80, height: 60).margin(leading: 100, top: 50)
                .onScroll {
                    precisely = precise ? 1 : 0
                    shifted = contains(modifiers, "shift") ? 1 : 0
                }
        }
        """)
        XCTAssertTrue(view.gestureScroll(at: inside, phase: [], momentum: [], dx: 0, dy: 3, timestamp: 1, precise: false, modifiers: [.shift]))
        XCTAssertEqual(number(view, "precisely"), 0, accuracy: 0.0001)
        XCTAssertEqual(number(view, "shifted"), 1, accuracy: 0.0001)
        XCTAssertTrue(view.gestureScroll(at: inside, phase: [], momentum: [], dx: 0, dy: 3, timestamp: 2))
        XCTAssertEqual(number(view, "precisely"), 1, accuracy: 0.0001)
        XCTAssertEqual(number(view, "shifted"), 0, accuracy: 0.0001)
    }

    func testARealWheelEventReachesTheHandlerThroughTheView() throws {
        let view = try handlerView()
        view.scrollWheel(with: wheel(dy: -12), at: inside)
        XCTAssertEqual(text(view, "phases"), ",")
        XCTAssertNotEqual(number(view, "total"), 0)
    }

    func testNativePhasesAndModifiersKeepTheirMeaning() {
        let phases: [(NSEvent.Phase, LoomEventPhase)] = [
            ([], []), (.mayBegin, .mayBegin), (.began, .began), (.changed, .changed), (.stationary, .stationary), (.ended, .ended), (.cancelled, .cancelled),
        ]
        for (native, portable) in phases { XCTAssertEqual(LoomEventPhase(native), portable) }
        let modifiers: [(NSEvent.ModifierFlags, LoomModifierFlags)] = [
            ([], []), (.shift, .shift), (.control, .control), (.option, .option), (.command, .command), ([.shift, .command], [.shift, .command]),
        ]
        for (native, portable) in modifiers { XCTAssertEqual(LoomModifierFlags(native), portable) }
        XCTAssertEqual(LoomView.keyModifiers([.control, .option, .command, .shift, .capsLock]), ["shift", "cmd", "option", "ctrl"])
    }
}

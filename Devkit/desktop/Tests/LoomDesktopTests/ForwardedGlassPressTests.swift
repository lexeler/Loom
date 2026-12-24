#if os(Linux) || os(Windows)
@testable import LoomDesktop
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import XCTest

final class ForwardedGlassPressTests: XCTestCase {
    func testForwardedPressesOnGroupedGlass() throws {
        try checkForwardedPresses(grouped: true)
    }

    func testForwardedPressesOnStandaloneGlass() throws {
        try checkForwardedPresses(grouped: false)
    }

    private func checkForwardedPresses(grouped: Bool) throws {
        let previousSurface = LoomView.makeSurface
        let previousNow = LoomHostMotion.now
        let previousGlassClock = GlassClock.override
        let previousNeedsFrame = LoomHostMotion.onNeedsFrame
        let previousDrawsFrames = Desktop.drawsFrames
        DesktopStage.install()
        Desktop.drawsFrames = true
        defer {
            LoomView.makeSurface = previousSurface
            LoomHostMotion.now = previousNow
            GlassClock.override = previousGlassClock
            LoomHostMotion.onNeedsFrame = previousNeedsFrame
            Desktop.drawsFrames = previousDrawsFrames
        }

        let size = CGSize(width: 240, height: 120)
        let window = LoomViewWindow(size: size)
        let source = """
        state generation = 0
        ZStack {
            HStack(spacing: 48) {
                if generation == 0 {
                    ZStack { Image("targetFace").frame(width: 32, height: 20) }
                        .frame(width: 64, height: 44).glass(interactive: true).id("target")
                } else if generation == 2 {
                    ZStack { Image("targetFace").frame(width: 32, height: 20).id("newFace") }
                        .frame(width: 64, height: 44).glass(interactive: true).id("target")
                } else {
                    Spacer().frame(width: 64, height: 44)
                }
                ZStack { Image("otherFace").frame(width: 32, height: 20) }
                    .frame(width: 64, height: 44).glass(interactive: true).id("other")
            }\(grouped ? ".glassGroup(spacing: 4)" : "")
        }.fillWidth().fillHeight()
        """
        let document = try LoomCompiler.compile(source)
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let view = LoomView(document: document, context: context,
                            frame: window.root.bounds, trust: .app)
        window.root.addSubview(view)
        let stage = try DesktopStage(window, title: "Forwarded glass press")
        let screen = stage.embed()
        let surface = try XCTUnwrap(view.surface as? Screen)
        screen.clock.uptime = { 1 }
        surface.clock.uptime = { 1 }
        let origin = LoomHostClock.now
        var time = 0.0
        LoomHostMotion.now = { origin + time }
        GlassClock.override = { time }
        var painted: [String: CGRect] = [:]
        surface.draw { name, canvas, rect in
            painted[name] = canvas.t.bounds(rect)
            return true
        }

        func draw(at seconds: Double) throws -> CGRect {
            time = seconds
            painted.removeAll()
            screen.frame(size, scale: 1, time: seconds)
            return try XCTUnwrap(painted["targetFace"])
        }

        _ = try draw(at: 0)
        let resting = try draw(at: 0)
        let other = try XCTUnwrap(painted["otherFace"])
        XCTAssertEqual(resting.size, CGSize(width: 32, height: 20))
        XCTAssertGreaterThan(other.minX, resting.maxX)
        let glass = try XCTUnwrap(view.element(id: "target"))
        let glassSize = glass.frame.size
        let lift = LoomView.glassPressTransform(size: glassSize, stretch: .zero)
        XCTAssertFalse(view.pressGlass(id: "missing", transform: lift, motion: .liftOn))
        XCTAssertEqual(try draw(at: 0.1), resting)
        XCTAssertEqual(painted["otherFace"], other)

        XCTAssertTrue(view.pressGlass(id: "target", transform: lift, motion: .liftOn))
        _ = try draw(at: 0.1)
        let lifted = try draw(at: 1.1)
        XCTAssertGreaterThan(lifted.width, resting.width)
        XCTAssertGreaterThan(lifted.height, resting.height)
        XCTAssertEqual(painted["otherFace"], other)

        let drag = LoomView.glassPressTransform(size: glassSize, stretch: CGPoint(x: 72, y: 0))
        XCTAssertTrue(view.pressGlass(id: "target", transform: drag, motion: .immediate))
        let dragged = try draw(at: 1.1)
        XCTAssertGreaterThan(dragged.midX, lifted.midX)
        XCTAssertEqual(painted["otherFace"], other)

        XCTAssertTrue(view.pressGlass(id: "target", transform: nil, motion: .liftOff))
        _ = try draw(at: 1.1)
        XCTAssertEqual(try draw(at: 2.7), resting)
        XCTAssertEqual(painted["otherFace"], other)

        XCTAssertTrue(view.pressGlass(id: "target", transform: drag, motion: .immediate))
        XCTAssertGreaterThan(try draw(at: 3).midX, resting.midX)
        view.publish("generation", .int(1))
        view.updateNow()
        painted.removeAll()
        screen.frame(size, scale: 1, time: 3)
        XCTAssertNil(painted["targetFace"])
        XCTAssertFalse(view.pressGlass(id: "target", transform: nil, motion: .liftOff))
        view.publish("generation", .int(2))
        view.updateNow()
        XCTAssertEqual(try draw(at: 3), resting)
        XCTAssertFalse(try XCTUnwrap(view.element(id: "target")) === glass)

        XCTAssertTrue(view.pressGlass(id: "target", transform: drag, motion: .immediate))
        XCTAssertGreaterThan(try draw(at: 3.3).midX, resting.midX)
        let replacement = try LoomCompiler.compile(source.replacingOccurrences(of: "newFace", with: "replacementFace"))
        view.update(context: context, document: replacement)
        let newSurface = try XCTUnwrap(view.surface as? Screen)
        XCTAssertFalse(newSurface === surface)
        newSurface.clock.uptime = { 1 }
        newSurface.draw { name, canvas, rect in
            painted[name] = canvas.t.bounds(rect)
            return true
        }
        XCTAssertEqual(try draw(at: 3.6), resting)
        painted.removeAll()
        surface.frame(size, scale: 1, time: 3.6)
        XCTAssertEqual(painted["targetFace"], resting)

    }
}
#endif

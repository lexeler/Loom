@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class LinearBarTests: XCTestCase {
    private let size = CGSize(width: 200, height: 40)
    private var changes: [Double] = []

    private func open(_ slider: String, state: String = "", rightToLeft: Bool = false) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile("""
        state at = 0.25
        \(state)
        VStack(spacing: 0) { \(slider).frame(width: 200, height: 40).id("bar").onChange { at = newValue; emit("change", newValue) } }
        """), title: "", size: size, state: [:], rightToLeft: rightToLeft)
        screen.clock.uptime = { 1000 }
        changes = []
        screen.emitted = { [unowned self] _, args in
            changes += args.compactMap(\.asDouble)
            return true
        }
        draw(screen)
        return screen
    }

    private func bar(_ options: String, _ modifiers: String = "") -> String { "Slider(at, min: 0, max: 1, lineWidth: 4).linear(\(options))\(modifiers)" }

    private func draw(_ screen: Screen, at time: Double = 0, scale: Double = 1) { screen.frame(size, scale: scale, time: time) }

    private func shown(_ screen: Screen) throws -> LinearBar.Shown {
        var found: LinearBar.Shown?
        screen.change(0) { $0.root.forEachDescendant { if let bar = ($0.renderObject as? Look)?.linear?.shown { found = bar } } }
        return try XCTUnwrap(found)
    }

    func testEveryOptionGivesTheRectanglesOfLoomUI() throws {
        let plain = try shown(open(bar("[:]")))
        XCTAssertEqual(plain.container, CGRect(x: 0, y: 36, width: 200, height: 4))
        XCTAssertEqual(plain.progress, CGRect(x: 0, y: 0, width: 50, height: 4))
        XCTAssertEqual(plain.fetching.width, 0)
        XCTAssertTrue(plain.ranges.isEmpty && plain.preview == nil && plain.scrubber == nil && plain.wait == nil)
        XCTAssertEqual(try shown(open(bar("[\"align\": \"top\"]"))).container.minY, 0)
        let padded = try shown(open(bar("[\"align\": \"center\"]", ".padding(leading: 20, trailing: 30)")))
        XCTAssertEqual(padded.container, CGRect(x: 20, y: 18, width: 150, height: 4))
        XCTAssertEqual(padded.progress.width, 37)
        let loaded = try shown(open(bar("[\"fetching\": 0.5, \"ranges\": [[0.2, 0.8], [0.9, 1]], \"preview\": 0.6]")))
        XCTAssertEqual(loaded.fetching, CGRect(x: 0, y: 0, width: 100, height: 4))
        XCTAssertEqual(loaded.ranges.map(\.minX), [40])
        XCTAssertEqual(loaded.ranges.first?.width ?? 0, 120, accuracy: 1e-9)
        XCTAssertEqual(loaded.preview, CGRect(x: 0, y: 0, width: 120, height: 4))
        XCTAssertNil(try shown(open(bar("[\"preview\": 0.2]"))).preview)
        XCTAssertEqual(try shown(open("Slider(0, min: 0, max: 1, lineWidth: 4).linear([\"minimum\": true])")).progress.width, 4)
    }

    func testRoundAndRadiusSetTheCorners() throws {
        func radii(_ options: String) throws -> [CGFloat] {
            var found: [CGFloat] = []
            try open(bar(options)).change(0) { $0.root.forEachDescendant { if $0.kind == .slider { found = [SeekBar.geometry($0).radius, SeekBar.geometry($0).progressRadius] } } }
            return found
        }
        XCTAssertEqual(try radii("[:]"), [0, 0])
        XCTAssertEqual(try radii("[\"round\": true]"), [2, 2])
        XCTAssertEqual(try radii("[\"round\": true, \"radius\": 1]"), [2, 1])
    }

    func testTheScrubberStaysInsideTheBarExceptWhileItPlays() throws {
        let size = CGSize(width: 12, height: 12), bounds = CGRect(x: 0, y: 0, width: 200, height: 40)
        func scrubber(_ slider: String) throws -> CGRect? {
            var found: CGRect?
            try open(slider).change(0) { runtime in
                runtime.root.forEachDescendant { if $0.kind == .slider { found = LinearBar().show($0, scrubbed: nil, in: bounds, scale: 1, visible: true, at: 1000, size: { _ in size }).scrubber } }
            }
            return found
        }
        XCTAssertEqual(try scrubber("Slider(0, min: 0, max: 1, lineWidth: 4).linear([\"scrubber\": \"dot\"])"), CGRect(x: 0, y: 14, width: 12, height: 12))
        XCTAssertEqual(try scrubber("Slider(1, min: 0, max: 1, lineWidth: 4).linear([\"scrubber\": \"dot\"])")?.minX, 188)
        XCTAssertEqual(try scrubber("Slider(1, min: 0, max: 1, lineWidth: 4).linear([\"scrubber\": \"dot\"]).playback([\"duration\": 10, \"speed\": 0])")?.minX, -6)
    }

    func testRightToLeftTheBarIsMirrored() throws {
        let screen = try open(bar("[\"align\": \"center\"]"), rightToLeft: true)
        XCTAssertEqual(try shown(screen).progress, CGRect(x: 0, y: 0, width: 50, height: 4))
        var corner = CGPoint.zero
        screen.change(0) { $0.root.forEachDescendant { if $0.kind == .slider { corner = Painter.window($0).apply(.zero) } } }
        XCTAssertEqual(corner.x, 200)
        screen.down(CGPoint(x: 50, y: 20), button: 0, clicks: 1, modifiers: 0)
        screen.up(CGPoint(x: 50, y: 20), button: 0, clicks: 1, modifiers: 0)
        XCTAssertEqual(changes, [0.75])
    }

    func testLeavingTheLinearTrackResetsItsPlaybackClock() throws {
        let screen = try open(bar("options", ".playback([\"duration\": 100])"), state: "state options = [:]")
        draw(screen, at: 5)
        XCTAssertEqual(try shown(screen).progress.width, 10)
        screen.show(["options": .null])
        draw(screen, at: 10)
        screen.change(0) { runtime in
            runtime.root.forEachDescendant { if $0.kind == .slider { XCTAssertNil(($0.renderObject as? Look)?.linear) } }
        }
        screen.show(["options": .record([:])])
        draw(screen, at: 30)
        XCTAssertEqual(try shown(screen).progress.width, 0)
    }

    func testPlaybackFollowsTheMediaClockSpeedAndSeekAndStopsAtItsEnd() throws {
        let screen = try open(bar("[:]", ".playback(clock)"), state: "state clock = [\"duration\": 100, \"begin\": 990, \"offset\": 10, \"seek\": 1]")
        func width(_ clock: Value? = nil, at time: Double) throws -> CGFloat {
            if let clock { screen.show(["clock": clock]) }
            draw(screen, at: time)
            return try shown(screen).progress.width
        }
        XCTAssertEqual(try width(at: 0), 40)
        XCTAssertEqual(try width(at: 29.95), 99)
        XCTAssertEqual(try width(["duration": 100, "begin": 990, "offset": 10.15, "seek": 1], at: 29.95), 99)
        XCTAssertEqual(try width(["duration": 100, "begin": 990, "offset": 10.15, "seek": 2], at: 29.95), 100)
        XCTAssertEqual(try width(["duration": 100, "begin": 1030, "offset": 20, "speed": 2, "seek": 3], at: 40), 80)
        XCTAssertEqual(try width(at: 500), 200)
        XCTAssertEqual(try width(at: 501), 200)
        XCTAssertEqual(try width(["duration": 100, "offset": 25, "speed": 0], at: 502), 50)
        XCTAssertEqual(try width(at: 600), 50)
        XCTAssertEqual(try width(.null, at: 601), 50)
    }

    func testOnlyAPlayingBarOnScreenAsksForFrames() throws {
        let playing = try open(bar("[:]", ".playback([\"duration\": 100])"))
        XCTAssertEqual(try shown(playing).wait ?? 0, 0.5, accuracy: 1e-9)
        draw(playing, at: 1, scale: 2)
        XCTAssertEqual(try shown(playing).wait ?? 0, 0.25, accuracy: 1e-9)
        draw(playing, at: 200)
        XCTAssertNil(try shown(playing).wait)
        XCTAssertNil(try shown(open(bar("[:]", ".playback([\"duration\": 100, \"speed\": 0])"))).wait)

        let scrolled = try Screen(document: LoomCompiler.compile("""
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    Rect().frame(width: 200, height: 60)
                    Slider(0, min: 0, max: 1, lineWidth: 4).linear([:]).playback(["duration": 100]).frame(width: 200, height: 40)
                    Rect().frame(width: 200, height: 200)
                }
            }.frame(width: 200, height: 40)
        }
        """), title: "", size: size, state: [:])
        scrolled.clock.uptime = { 1000 }
        draw(scrolled)
        XCTAssertNil(try shown(scrolled).wait)
        for (offset, plays) in [(20, false), (21, true), (30, true), (99, true), (100, false), (120, false)] as [(CGFloat, Bool)] {
            scrolled.change(0) { $0.root.forEachDescendant { if $0.kind == .scroll { $0.scrollOffset.y = offset } } }
            draw(scrolled, at: 10)
            XCTAssertEqual(try shown(scrolled).wait != nil, plays, "\(offset)")
            XCTAssertEqual(try shown(scrolled).progress.width, 20)
        }
    }

    func testADragHoldsAPlayingBarUnderThePointerUntilTheRelease() throws {
        let screen = try open(bar("[\"live\": false]", ".playback([\"duration\": 100, \"begin\": 1000, \"speed\": 0]).padding(h: 50)"))
        XCTAssertEqual(try shown(screen).progress.width, 0)
        screen.down(CGPoint(x: 100, y: 20), button: 0, clicks: 1, modifiers: 0)
        draw(screen)
        XCTAssertEqual(try shown(screen).progress.width, 50)
        screen.move(CGPoint(x: 125, y: 20), held: true)
        draw(screen)
        XCTAssertEqual(try shown(screen).progress.width, 75)
        XCTAssertNil(try shown(screen).wait)
        XCTAssertEqual(changes, [])
        screen.up(CGPoint(x: 125, y: 20), button: 0, clicks: 1, modifiers: 0)
        draw(screen)
        XCTAssertEqual(changes, [0.75])
        XCTAssertEqual(try shown(screen).progress.width, 0)
    }

    func testArrowKeysMoveAFocusedBar() throws {
        let screen = try open("Slider(at, min: 0, max: 1, step: 0.25, lineWidth: 4).linear([\"round\": true])")
        for key in ["tab", "right", "right", "left"] {
            screen.key(key, modifiers: 0)
            draw(screen)
        }
        XCTAssertEqual(changes, [0.5, 0.75, 0.5])
        XCTAssertEqual(try shown(screen).progress.width, 100)
    }

    func testASliderWithoutTheOptionsKeepsItsKnob() throws {
        for slider in ["Slider(at, min: 0, max: 1, lineWidth: 4)", "Slider(at, min: 0, max: 1).linear([:])"] {
            let screen = try open(slider)
            var bars: [LinearBar?] = []
            screen.change(0) { $0.root.forEachDescendant { if $0.kind == .slider { bars.append(($0.renderObject as? Look)?.linear) } } }
            XCTAssertEqual(bars.count, 1)
            XCTAssertTrue(bars.allSatisfy { $0 == nil }, slider)
        }
    }
}

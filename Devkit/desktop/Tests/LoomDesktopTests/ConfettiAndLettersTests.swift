#if os(Linux) || os(Windows)
@testable import LoomDesktop
@testable import Loom2D
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class ConfettiAndLettersTests: XCTestCase {
    private static var activeCapture: (() -> Void)?

    private let size = CGSize(width: 320, height: 240)
    private var time = 0.0

    override func setUp() {
        super.setUp()
        prepareDesktopText()
    }

    private func open(_ source: String, trust: LoomTrust = .app) throws -> Screen {
        time = 0
        let screen = try Screen(document: try LoomCompiler.compile(source), title: "", size: size, state: [:], trust: trust)
        screen.clock.uptime = { 0 }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func run(_ screen: Screen, _ seconds: Double) {
        let steps = Int((seconds * 60).rounded())
        for _ in 0..<steps {
            time += 1.0 / 60
            screen.frame(size, scale: 1, time: time)
        }
    }

    private func picture(_ source: String, _ act: @escaping (Screen) throws -> Void = { _ in }) throws -> Data {
        var opened: Result<Screen, Error>?
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        Self.activeCapture = {
            let screen = opened ?? Result {
                let screen = try self.open(source)
                try act(screen)
                return screen
            }
            opened = screen
            (try? screen.get())?.frame(self.size, scale: 1, time: self.time)
        }
        defer {
            Self.activeCapture = nil
            try? FileManager.default.removeItem(at: file)
        }
        XCTAssertTrue(loom_host_capture(file.path, Float(size.width), Float(size.height), 1, { _, _, _, _ in
            ConfettiAndLettersTests.activeCapture?()
        }, { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
        _ = try XCTUnwrap(opened).get()
        return try Data(contentsOf: file)
    }

    func testBurstAndConfettiRenderFadeStopFramesAndSettleOnce() throws {
        let source = """
        import p2d
        state rests = 0
        on settle() { rests += 1 }
        Physics(gravity: [0, 1200]) {
            Rect().frame(width: 40, height: 40).offset(x: 10, y: 10).opacity(0)
        }.frame(width: 320, height: 240).id("world")
        """
        let screen = try open(source)
        let physics = try XCTUnwrap(screen.physicsSimulation)
        let container = try XCTUnwrap(screen.element(withId: "world"))

        physics.perform("p2d.burst", [.double(160), .double(120), .double(40), .double(700), .list([.string("#ff0000"), .string("#00ff00")])])
        XCTAssertEqual(physics.portableParticleCount, 40)
        let samples = physics.particleSamples(in: container)
        XCTAssertEqual(samples.count, 40)
        XCTAssertTrue(samples.allSatisfy { $0.rgb == 0xFF0000 || $0.rgb == 0x00FF00 })

        physics.perform("p2d.confetti", [.double(20)])
        XCTAssertEqual(physics.portableParticleCount, 60)

        physics.perform("p2d.burst", [.double(.nan), .double(100), .double(10)])
        XCTAssertEqual(physics.portableParticleCount, 60)

        run(screen, 5.0)
        XCTAssertEqual(physics.portableParticleCount, 0)
        XCTAssertTrue(physics.particleSamples(in: container).isEmpty)
        XCTAssertEqual(screen.runtime.value(of: "rests"), .int(1))
        XCTAssertTrue(screen.clock.frames.isEmpty)
        XCTAssertNil(screen.clock.next)

        let steps = physics.stats.steps
        run(screen, 0.5)
        XCTAssertEqual(physics.stats.steps, steps)
        XCTAssertEqual(screen.runtime.value(of: "rests"), .int(1))

        func burst(_ screen: Screen) { screen.physicsSimulation?.perform("p2d.burst", [.double(160), .double(120), .double(40), .double(700)]) }
        let empty = try picture(source)
        XCTAssertNotEqual(try picture(source, burst), empty)
        XCTAssertEqual(try picture(source) { burst($0); self.run($0, 5) }, empty)
    }

    func testPiecesStayInsideTheirContainer() throws {
        func source(cover: Bool) -> String {
            """
            import p2d
            ZStack {
                Rect().fill("#ffffff").frame(width: 320, height: 240)
                Physics(gravity: [0, 1200], bounds: false) {
                    Rect().frame(width: 20, height: 20).opacity(0)
                }.frame(width: 100, height: 60).offset(x: 20, y: -30)
                \(cover ? "Rect().fill(\"#000000\").frame(width: 100, height: 60).offset(x: 20, y: -30)" : "")
            }.frame(width: 320, height: 240)
            """
        }
        func burst(_ screen: Screen) {
            screen.physicsSimulation?.perform("p2d.burst", [.double(50), .double(30), .double(200), .double(500)])
            run(screen, 0.4)
        }
        XCTAssertNotEqual(try picture(source(cover: false), burst), try picture(source(cover: false)))
        XCTAssertEqual(try picture(source(cover: true), burst), try picture(source(cover: true)))
    }

    func testParticleLimitFollowsTrustLevel() throws {
        let untrusted = try open("""
        import p2d
        Physics(gravity: [0, 1200]) {
            Rect().frame(width: 20, height: 20).opacity(0)
        }.frame(width: 320, height: 240).id("world")
        """, trust: .untrusted)
        let untrustedPhysics = try XCTUnwrap(untrusted.physicsSimulation)
        untrustedPhysics.perform("p2d.burst", [.double(100), .double(100), .double(1000), .double(500)])
        XCTAssertEqual(untrustedPhysics.portableParticleCount, 300)

        let app = try open("""
        import p2d
        Physics(gravity: [0, 1200]) {
            Rect().frame(width: 20, height: 20).opacity(0)
        }.frame(width: 320, height: 240).id("world")
        """, trust: .app)
        let appPhysics = try XCTUnwrap(app.physicsSimulation)
        appPhysics.perform("p2d.burst", [.double(100), .double(100), .double(1000), .double(500)])
        XCTAssertEqual(appPhysics.portableParticleCount, 1000)
    }

    func testLettersActionsRenderReturnAndSettleOnce() throws {
        let source = """
        import p2d
        state rests = 0
        on settle() { rests += 1 }
        Physics(gravity: [0, 1500]) {
            Text("Hover me").font(24).padding(20).offset(x: 40, y: 120).letters().id("msg")
        }.frame(width: 320, height: 240).id("world")
        """
        let screen = try open(source)
        let physics = try XCTUnwrap(screen.physicsSimulation)
        XCTAssertEqual(physics.activePortableLetterSets, 0)
        XCTAssertTrue(screen.clock.frames.isEmpty)

        physics.perform("p2d.jump", [.string("msg")])
        XCTAssertEqual(physics.activePortableLetterSets, 1)
        XCTAssertEqual(physics.portableLetterBodies, 7)

        run(screen, 0.15)
        XCTAssertEqual(physics.portableLetterBodies, 7)

        physics.perform("p2d.push", [.string("msg"), .double(20), .double(-40)])
        physics.perform("p2d.velocity", [.string("msg"), .double(0), .double(-120)])
        physics.perform("p2d.spin", [.string("msg"), .double(90)])
        physics.perform("p2d.toss", [.string("msg")])
        XCTAssertEqual(physics.activePortableLetterSets, 1)

        run(screen, 7.0)
        XCTAssertEqual(physics.activePortableLetterSets, 0)
        XCTAssertEqual(physics.portableLetterBodies, 0)
        XCTAssertEqual(screen.runtime.value(of: "rests"), .int(1))
        XCTAssertTrue(screen.clock.frames.isEmpty)
        XCTAssertNil(screen.clock.next)

        run(screen, 0.5)
        XCTAssertEqual(screen.runtime.value(of: "rests"), .int(1))

        func jump(_ screen: Screen) { screen.physicsSimulation?.perform("p2d.jump", [.string("msg")]) }
        let plain = try picture(source)
        XCTAssertNotEqual(plain, try picture(source.replacingOccurrences(of: "Hover me", with: " ")))
        XCTAssertNotEqual(try picture(source) { jump($0); self.run($0, 0.15) }, plain)
        XCTAssertEqual(try picture(source) { jump($0); self.run($0, 7) }, plain)
    }

    func testLettersPreserveWrapRTLAndRichStyles() throws {
        let wrapped = try open("""
        import p2d
        Physics(gravity: [0, 1500]) {
            Text("one two three four").font(20).frame(width: 90).lineLimit(0).letters().id("msg")
        }.frame(width: 320, height: 240)
        """)
        let wrappedElement = try XCTUnwrap(wrapped.element(withId: "msg"))
        let wrappedLetters = try XCTUnwrap(DesktopPhysicsLetters(element: wrappedElement, type: wrapped.type))
        defer { wrappedLetters.end() }
        XCTAssertGreaterThan(Set(wrappedLetters.frames.map { $0.midY.rounded() }).count, 1)

        let rtl = try open("""
        import p2d
        Physics(gravity: [0, 1500]) {
            Text("مرحبا").font(22).letters().id("msg")
        }.frame(width: 320, height: 240)
        """)
        let rtlElement = try XCTUnwrap(rtl.element(withId: "msg"))
        let rtlLetters = try XCTUnwrap(DesktopPhysicsLetters(element: rtlElement, type: rtl.type))
        defer { rtlLetters.end() }
        let centers = rtlLetters.frames.map(\.midX)
        XCTAssertEqual(centers.count, 5)
        XCTAssertEqual(centers, centers.sorted(by: >))

        let styled = try open("""
        import p2d
        Physics(gravity: [0, 1500]) {
            Text { Span("Hi").background(.red) }.font(20).letters().id("msg")
        }.frame(width: 320, height: 240)
        """)
        let styledElement = try XCTUnwrap(styled.element(withId: "msg"))
        let styledLetters = try XCTUnwrap(DesktopPhysicsLetters(element: styledElement, type: styled.type))
        defer { styledLetters.end() }
        XCTAssertEqual(styledLetters.frames.count, 2)
    }

    func testTextChangeEndsActiveLettersAndFreesBodies() throws {
        let screen = try open("""
        import p2d
        state label = "Hello"
        Physics(gravity: [0, 1500]) {
            Text(label).font(20).letters().id("msg")
        }.frame(width: 320, height: 240)
        """)
        let physics = try XCTUnwrap(screen.physicsSimulation)
        physics.perform("p2d.jump", [.string("msg")])
        XCTAssertEqual(physics.activePortableLetterSets, 1)
        XCTAssertEqual(physics.portableLetterBodies, 5)

        screen.runtime.set("label", .string("World!"))
        screen.frame(size, scale: 1, time: time + 1.0 / 60)
        XCTAssertEqual(physics.activePortableLetterSets, 0)
        XCTAssertEqual(physics.portableLetterBodies, 0)
    }

    func testDocumentWithoutPhysicsHasNoWorldOrFrames() throws {
        let screen = try open("Text(\"plain\").padding(12)")
        XCTAssertNil(screen.physicsSimulation)
        XCTAssertTrue(screen.clock.frames.isEmpty)
        XCTAssertNil(screen.clock.next)
    }
}
#endif

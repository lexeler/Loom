#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class PluginHooksRuleTests: XCTestCase {
    private final class Measurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { .zero }
        func imageSize(_ element: Element) -> CGSize { .zero }
    }

    private final class Surface: LoomViewSurface {
        let session: LoomLayoutSession
        var inputCaptureHint: String?
        var textFieldInset: CGFloat = 8
        var pluginPoses: ((Element) -> LoomPluginPose?)?

        init(_ request: LoomViewSurfaceRequest) {
            session = LoomLayoutSession(document: request.document, state: request.state, measurer: Measurer(), environment: request.environment,
                                        libraries: request.context.libraries, trust: request.trust)
        }

        func wear(_ theme: LoomTheme) {}
    }

    private final class Fake: LoomViewPlugin {
        static var queue: [Fake] = []
        static let registered: Void = {
            for _ in 0..<4 { LoomPlugins.register { _, document in document.meta["plugin"]?.asString == "hooks" && !queue.isEmpty ? queue.removeFirst() : nil } }
        }()

        let name: String
        var needs: LoomPluginNeeds = []
        var transformOrder = 100
        var renderOrder = 100
        var ownsPose = false
        var moves: [String: LoomTransform3D] = [:]
        var hits: [String: LoomTransform3D] = [:]
        var consumes = Set<String>()
        var log: [String] = []

        init(_ name: String) { self.name = name }

        func transform(for element: Element) -> LoomPluginTransform? { moves[element.style.id] }
        func hitTransform(for element: Element) -> LoomPluginTransform? { hits[element.style.id] }
        func detach(_ view: LoomView) { log.append("detach") }
        func mouseMoved(_ view: LoomView, at point: CGPoint?) { log.append(point.map { "moved \(Int($0.x)),\(Int($0.y))" } ?? "left") }
        func keyDown(_ view: LoomView, event: LoomInputEvent) -> Bool { log.append("down \(LoomPlugins.keyName(event))"); return consumes.contains("key") }
        func keyUp(_ view: LoomView, event: LoomInputEvent) -> Bool { log.append("up \(LoomPlugins.keyName(event))"); return consumes.contains("key") }
        func scrollWheel(_ view: LoomView, at point: CGPoint, event: LoomInputEvent) -> Bool { log.append("wheel"); return consumes.contains("wheel") }
        func didScroll(_ view: LoomView, _ scroll: Element) { log.append("scrolled \(scroll.style.id) \(Int(scroll.scrollOffset.y))") }
    }

    private final class Key: LoomInputEvent {
        var eventKind: LoomEventKind
        weak var eventWindow: LoomHostWindow?
        var eventPhase: LoomEventPhase = []
        var eventMomentum: LoomEventPhase = []
        var eventModifiers: LoomModifierFlags = []
        var rawScrollDelta: (x: Double, y: Double, count: Int) = (0, 0, 0)
        let timestamp = 0.0
        var locationInWindow = CGPoint.zero
        let eventNumber = 0, clickCount = 0
        let deltaX: CGFloat = 0, deltaY: CGFloat = 0
        var scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0
        let hasPreciseScrollingDeltas = true, isDirectionInvertedFromDevice = true
        let magnification: CGFloat = 0, rotation: Float = 0
        let keyCode: UInt16
        let isARepeat = false
        let characters: String?
        var charactersIgnoringModifiers: String? { characters }

        init(_ kind: LoomEventKind, code: UInt16, _ text: String?) { (eventKind, keyCode, characters) = (kind, code, text) }
    }

    private static let source = """
    meta plugin = "hooks"
    ScrollView {
        VStack(spacing: 0) {
            Rect().frame(width: 40, height: 40).id("a")
            Rect().frame(width: 40, height: 40).id("b")
            Rect().frame(width: 40, height: 400).id("tall")
        }
    }.id("feed")
    """

    override func setUp() {
        _ = Fake.registered
        Fake.queue = []
        LoomView.makeSurface = { Surface($0) }
    }

    override func tearDown() {
        Fake.queue = []
        LoomView.makeSurface = nil
    }

    private func open(_ plugins: [Fake], source: String = source) throws -> LoomView {
        Fake.queue = plugins
        return LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(x: 0, y: 0, width: 100, height: 100), trust: .app)
    }

    private func poses(_ view: LoomView) -> ((Element) -> LoomPluginPose?)? { (view.surface as? Surface)?.pluginPoses }

    private func shift(_ x: CGFloat, _ y: CGFloat) -> LoomTransform3D { .identity.translatedBy(x: x, y: y, z: 0) }

    func testOnlyAPluginThatAsksForTransformsMovesViewsAndOnlyOneThatAsksForHitsMapsClicks() throws {
        let mover = Fake("mover"), mapper = Fake("mapper"), idle = Fake("idle")
        mover.needs = [.transforms]
        mover.moves = ["a": shift(5, 0)]
        mapper.needs = [.hitMapping]
        mapper.hits = ["b": shift(0, 7)]
        idle.moves = ["a": shift(500, 0)]
        let view = try open([mover, mapper, idle])
        let pose = try XCTUnwrap(poses(view))
        let a = try XCTUnwrap(view.element(id: "a")), b = try XCTUnwrap(view.element(id: "b")), tall = try XCTUnwrap(view.element(id: "tall"))
        XCTAssertEqual(pose(a)?.transform, CGAffineTransform(translationX: 5, y: 0))
        XCTAssertNil(pose(a)?.hit)
        XCTAssertNil(pose(b)?.transform)
        XCTAssertEqual(pose(b)?.hit, CGAffineTransform(translationX: 0, y: 7))
        XCTAssertEqual(pose(b)?.forHits?.transform, CGAffineTransform(translationX: 0, y: 7))
        XCTAssertEqual(pose(a)?.forHits?.transform, CGAffineTransform(translationX: 5, y: 0))
        XCTAssertNil(pose(tall))
    }

    func testNoPluginThatMovesAnythingLeavesTheSurfaceAlone() throws {
        let view = try open([Fake("quiet")])
        XCTAssertNil(poses(view))
        XCTAssertEqual(view.plugins.count, 1)
        XCTAssertNil(try open([], source: "Rect().id(\"x\")").surface.pluginPoses)
    }

    func testMovesAddUpInTheOrderOfTheirTransformOrder() throws {
        func center(_ first: Int, _ second: Int) throws -> CGPoint {
            let scaler = Fake("scaler"), mover = Fake("mover")
            scaler.needs = [.transforms]
            scaler.transformOrder = first
            scaler.moves = ["a": LoomTransform3D.identity.scaledBy(x: 2, y: 2, z: 1)]
            mover.needs = [.transforms]
            mover.transformOrder = second
            mover.moves = ["a": shift(10, 0)]
            let view = try open([scaler, mover])
            return CGPoint.zero.applying(try XCTUnwrap(poses(view)?(try XCTUnwrap(view.element(id: "a")))?.transform))
        }
        XCTAssertEqual(try center(100, 200).x, 10, accuracy: 0.001)
        XCTAssertEqual(try center(200, 100).x, 20, accuracy: 0.001)
    }

    func testAPluginOwnsThePoseOnlyForTheViewsItMoves() throws {
        let owner = Fake("owner"), other = Fake("other")
        owner.needs = [.transforms]
        owner.ownsPose = true
        owner.moves = ["a": shift(1, 0)]
        other.needs = [.transforms, .hitMapping]
        other.moves = ["b": shift(2, 0)]
        other.hits = ["b": shift(3, 0)]
        let view = try open([owner, other]), pose = try XCTUnwrap(poses(view))
        XCTAssertEqual([pose(try XCTUnwrap(view.element(id: "a")))?.ownsTransform, pose(try XCTUnwrap(view.element(id: "b")))?.ownsTransform], [true, false])
        XCTAssertEqual(pose(try XCTUnwrap(view.element(id: "b")))?.ownsHit, false)
    }

    func testAMoveThatIsNotANumberIsIgnored() throws {
        let broken = Fake("broken"), fine = Fake("fine")
        broken.needs = [.transforms, .hitMapping]
        broken.moves = ["a": shift(.nan, 0), "b": shift(.infinity, 0)]
        broken.hits = ["a": shift(0, .nan)]
        fine.needs = [.transforms]
        fine.moves = ["a": shift(4, 0)]
        let view = try open([broken, fine]), pose = try XCTUnwrap(poses(view))
        XCTAssertEqual(pose(try XCTUnwrap(view.element(id: "a")))?.transform, CGAffineTransform(translationX: 4, y: 0))
        XCTAssertNil(pose(try XCTUnwrap(view.element(id: "a")))?.hit)
        XCTAssertNil(pose(try XCTUnwrap(view.element(id: "b"))))
    }

    func testKeysWheelAndPointerGoToThePluginsInTheirRenderOrderUntilOneTakesThem() throws {
        let late = Fake("late"), early = Fake("early")
        late.renderOrder = 500
        early.renderOrder = 10
        early.consumes = ["wheel"]
        late.consumes = ["key"]
        let view = try open([late, early])
        XCTAssertEqual(view.plugins.map { ($0 as? Fake)?.name }, ["early", "late"])
        XCTAssertTrue(view.pluginTakesKey(Key(.keyDown, code: 0, "a"), down: true))
        view.pluginHover(at: CGPoint(x: 3, y: 4))
        view.pluginHover(at: nil)
        XCTAssertTrue(view.pluginTakesWheel(Key(.scroll, code: 0, nil), at: .zero))
        XCTAssertEqual(early.log, ["down a", "moved 3,4", "left", "wheel"])
        XCTAssertEqual(late.log, ["down a", "moved 3,4", "left"])
        XCTAssertTrue(view.pluginTakesKey(Key(.keyUp, code: 123, nil), down: false))
        XCTAssertEqual(late.log.last, "up left")
    }

    func testAPluginHearsEveryViewThatScrollsOnceAndStopsAfterTheDocumentIsReplaced() throws {
        let first = Fake("first")
        let view = try open([first])
        let feed = try XCTUnwrap(view.element(id: "feed"))
        view.advanceScrolling()
        view.scroll(feed, by: 30)
        view.advanceScrolling()
        view.advanceScrolling()
        XCTAssertEqual(first.log.filter { $0.hasPrefix("scrolled") }, ["scrolled feed 30"])
        let second = Fake("second")
        Fake.queue = [second]
        view.reload(context: LoomUIContext(theme: .light, localize: { $0 }), document: try LoomCompiler.compile(Self.source.replacingOccurrences(of: "tall", with: "taller")))
        XCTAssertEqual(first.log.last, "detach")
        view.advanceScrolling()
        view.scroll(try XCTUnwrap(view.element(id: "feed")), by: 20)
        view.advanceScrolling()
        XCTAssertEqual(first.log.filter { $0.hasPrefix("scrolled") }.count, 1)
        XCTAssertEqual(second.log.filter { $0.hasPrefix("scrolled") }, ["scrolled feed 20"])
    }
}
#endif

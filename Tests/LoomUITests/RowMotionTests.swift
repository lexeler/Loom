import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class RowMotionTests: XCTestCase {
    static let behaviors = [
        "1. The policy comes from a document: meta duration, curve and resizeTolerance, and the entryDirectives (128) and clippingDirectives (32) state tables; a missing document gives 0.2 s easeOut and empty tables",
        "2. Rows that survive a keyed insert slide from their presented frame to the new one with an additive position animation on the policy's duration and curve",
        "3. A row the plan fades in gets an opacity animation from 0 when its entry directive asks for it",
        "4. A removed row in the plan's fadeOut leaves a snapshot ghost that fades out above the rows and is gone after the motion",
        "5. slideViewport slides the view's layer additively and copies the running slide onto every follower, with the same start, including followers added while it runs",
    ]

    private let policySource = """
    meta duration = 0.3
    meta curve = "linear"
    meta resizeTolerance = 0.5
    func flag(bits, place) = floor(bits / place) % 2 == 1
    state entryDirectives = map(range(128), bits => (flag(bits, 4) ? 1 : 0) + (flag(bits, 32) ? 4 : 0))
    state clippingDirectives = map(range(32), bits => false)
    Spacer()
    """

    private func policy() throws -> LoomRowMotion.Policy {
        LoomRowMotion.Policy(document: try LoomCompiler.compile(policySource))
    }

    private func makeList(_ rows: [Int]) throws -> LoomView {
        let document = try LoomCompiler.compile("""
        state rows = []
        ScrollView {
            List(spacing: 0) {
                for row in rows key row {
                    Rect().frame(height: 40).fillWidth().background("#3366ff").id("r\\(row)")
                }
            }
        }.fillWidth().fillHeight()
        """)
        let view = LoomView(document: document, context: LoomUIContext(theme: .light, localize: { $0 }),
                            initialState: ["rows": .list(rows.map { .int($0) })],
                            frame: NSRect(x: 0, y: 0, width: 200, height: 200), trust: .app)
        view.structuralAnimation = 0
        view.updateNow()
        return view
    }

    private func targets(_ view: LoomView, root: CALayer, presented: Bool) -> [AnyHashable: LoomRowMotion.Target] {
        rows(view).compactMapValues { LoomRowMotion.drawnTarget(of: $0, view: view, root: root, presented: presented) }
    }

    private func rows(_ view: LoomView) -> [AnyHashable: Element] {
        Dictionary(uniqueKeysWithValues: (0 ... 4).compactMap { id in view.element(id: "r\(id)").map { (AnyHashable(id), $0) } })
    }

    func testThePolicyIsReadFromTheDocument() throws {
        let policy = try policy()
        XCTAssertEqual(policy.duration, 0.3)
        XCTAssertEqual(policy.curve, .linear)
        XCTAssertEqual(policy.resizeTolerance, 0.5)
        XCTAssertEqual(policy.entryDirectives.count, 128)
        XCTAssertEqual(policy.entryDirectives[4], 1)
        XCTAssertEqual(policy.entryDirectives[32], 4)
        XCTAssertEqual(policy.entryDirectives[36], 5)
        XCTAssertEqual(policy.clippingDirectives, [Bool](repeating: false, count: 32))

        let fallback = LoomRowMotion.Policy(document: nil)
        XCTAssertEqual(fallback.duration, 0.2)
        XCTAssertEqual(fallback.curve, .easeOut)
        XCTAssertEqual(fallback.entryDirectives, [Int](repeating: 0, count: 128))
        let eased = LoomRowMotion.Policy(document: try LoomCompiler.compile("meta curve = \"easeInOut\"\nSpacer()"))
        XCTAssertEqual(eased.curve, .easeInEaseOut)
        XCTAssertEqual(eased.timing, CAMediaTimingFunction(name: .easeInEaseOut))
    }

    func testAKeyedInsertSlidesTheSurvivorsAndFadesTheNewRow() throws {
        let view = try makeList([1, 2, 3])
        let root = try XCTUnwrap(view.layer)
        let before = targets(view, root: root, presented: false)
        let motion = LoomRowMotion(policy: try policy())
        motion.scheduleRestore = { _, work in work() }
        motion.begin(view: view, rows: { self.rows(view) })
        view.runtime.set("rows", .list([0, 1, 2, 3].map { .int($0) }))
        view.updateNow()
        motion.end(LoomRowMotionPlan(slides: true, fadeIn: [0]), view: view, rows: { self.rows(view) })

        let after = targets(view, root: root, presented: false)
        for id in 1 ... 3 {
            let was = try XCTUnwrap(before[AnyHashable(id)])
            let now = try XCTUnwrap(after[AnyHashable(id)])
            XCTAssertEqual(now.frame.minY - was.frame.minY, 40, accuracy: 0.5)
            for layer in now.layers {
                let slide = try XCTUnwrap(layer.animation(forKey: LoomRowMotion.positionKey) as? CABasicAnimation)
                XCTAssertTrue(slide.isAdditive)
                XCTAssertEqual(abs(try XCTUnwrap((slide.fromValue as? NSValue)?.pointValue.y)), 40, accuracy: 0.5)
                XCTAssertEqual(slide.duration, 0.3)
                XCTAssertEqual(slide.timingFunction, CAMediaTimingFunction(name: .linear))
            }
        }
        let inserted = try XCTUnwrap(after[AnyHashable(0)])
        XCTAssertFalse(inserted.layers.isEmpty)
        for layer in inserted.layers {
            let fade = try XCTUnwrap(layer.animation(forKey: "opacity") as? CABasicAnimation)
            XCTAssertEqual((fade.fromValue as? NSNumber)?.floatValue, 0)
            XCTAssertEqual(fade.duration, 0.3)
            XCTAssertNil(layer.animation(forKey: LoomRowMotion.positionKey))
        }
        XCTAssertFalse(motion.isActive)
    }

    func testARemovedRowFadesOutAsAGhost() throws {
        let view = try makeList([1, 2, 3])
        let root = try XCTUnwrap(view.layer)
        let motion = LoomRowMotion(policy: try policy())
        motion.scheduleRestore = { _, work in work() }
        let sublayers = root.sublayers?.count ?? 0
        motion.begin(view: view, removing: [2], rows: { self.rows(view) })
        view.runtime.set("rows", .list([1, 3].map { .int($0) }))
        view.updateNow()
        motion.end(LoomRowMotionPlan(slides: true, fadeOut: [2]), view: view, rows: { self.rows(view) })

        let ghost = try XCTUnwrap(root.sublayers?.last)
        XCTAssertEqual(root.sublayers?.count, sublayers + 1)
        XCTAssertNotNil(ghost.contents)
        XCTAssertEqual(ghost.zPosition, 1)
        XCTAssertEqual(ghost.opacity, 0)
        let fade = try XCTUnwrap(ghost.animation(forKey: "opacity") as? CABasicAnimation)
        XCTAssertEqual((fade.fromValue as? NSNumber)?.floatValue, 1)
        XCTAssertEqual((fade.toValue as? NSNumber)?.floatValue, 0)
        XCTAssertEqual(fade.duration, 0.3)
        fade.delegate?.animationDidStop?(fade, finished: true)
        XCTAssertNil(ghost.superlayer)
    }

    func testViewportSlidesReachEveryFollowerWithTheSameStart() throws {
        let context = LoomUIContext(theme: .light, localize: { $0 })
        let document = try LoomCompiler.compile("Spacer()")
        let frame = NSRect(x: 0, y: 0, width: 100, height: 100)
        let history = LoomView(document: document, context: context, frame: frame, trust: .app)
        let early = LoomView(document: document, context: context, frame: frame, trust: .app)
        let late = LoomView(document: document, context: context, frame: frame, trust: .app)
        early.wantsLayer = true
        late.wantsLayer = true
        history.followViewportSlides(early)
        history.slideViewport(by: 0, duration: 0.25, timing: CAMediaTimingFunction(name: .easeOut))
        XCTAssertNil(history.layer?.animationKeys())

        history.slideViewport(by: 24, duration: 0.25, timing: CAMediaTimingFunction(name: .easeOut))
        let layer = try XCTUnwrap(history.layer)
        let key = try XCTUnwrap(layer.animationKeys()?.first { $0.hasPrefix(LoomView.viewportSlidePrefix) })
        let slide = try XCTUnwrap(layer.animation(forKey: key) as? CABasicAnimation)
        XCTAssertTrue(slide.isAdditive)
        XCTAssertEqual((slide.fromValue as? NSValue)?.pointValue.y, 24)
        XCTAssertEqual(slide.duration, 0.25)
        let start = layer.convertTime(slide.beginTime, to: nil)

        history.followViewportSlides(late)
        for follower in [early, late] {
            let copy = try XCTUnwrap(follower.layer?.animation(forKey: key) as? CABasicAnimation)
            XCTAssertEqual((copy.fromValue as? NSValue)?.pointValue.y, 24)
            XCTAssertEqual(try XCTUnwrap(follower.layer).convertTime(copy.beginTime, to: nil), start, accuracy: 0.000_001)
        }

        history.stopFollowingViewportSlides(late)
        history.slideViewport(by: -10, duration: 0.25, timing: CAMediaTimingFunction(name: .easeOut))
        XCTAssertEqual(early.layer?.animationKeys()?.count, 2)
        XCTAssertEqual(late.layer?.animationKeys()?.count, 1)
    }
}

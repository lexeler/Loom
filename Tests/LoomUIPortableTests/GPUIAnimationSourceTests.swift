#if DEBUG || os(Linux) || os(Windows)
import Foundation
import LoomGeometry
import XCTest
@testable import LoomUI

final class GPUIAnimationSourceTests: XCTestCase {
    private typealias Tracks = GPUILayerTracks
    private typealias Source = GPUIAnimationSource

    private final class Animation {
        let source: Source
        private(set) var reads = 0

        init(_ source: Source) { self.source = source }

        func read() -> Source {
            reads += 1
            return source
        }
    }

    private func tracks(_ sources: [Source?], transform: LoomTransform3D? = nil, looks: Looks? = nil) -> Tracks? {
        tracks(sources.map { $0.map(Animation.init) }, after: nil, transform: transform, looks: looks)
    }

    private func tracks(_ animations: [Animation?], after last: Tracks?, transform: LoomTransform3D? = nil, looks: Looks? = nil) -> Tracks? {
        Tracks(animations, after: last, transform: transform, looks: looks, source: { $0.read() }) { _, value in
            (value as? Double).map { SIMD4(repeating: $0) }
        }
    }

    private func basic(_ path: String? = "opacity", from: Any? = 0.0, to: Any? = 1.0, begin: Double = 1, duration: Double = 1,
                       hasBy: Bool = false, additive: Bool = false, cumulative: Bool = false, function: Bool = false,
                       ease: Tracks.Ease? = nil, stiffness: Double? = nil) -> Source {
        let property = Source.Property(path: path, isAdditive: additive, isCumulative: cumulative, hasValueFunction: function)
        let spring = stiffness.map { (mass: 1.0, stiffness: $0, damping: 20.0, velocity: 0.0) }
        return Source(clock: .init(begin: begin, duration: duration), ease: ease,
                      kind: .basic(property, .init(from: from, to: to, hasBy: hasBy, spring: spring)))
    }

    private func keys(_ keys: Source.Keys) -> Source {
        Source(clock: .init(begin: 1, duration: 1), ease: nil, kind: .keys(.init(path: "opacity"), keys))
    }

    private func opacity(_ tracks: Tracks?, at time: Double, from model: Float = 0.5) throws -> Double {
        var shown = GPUIAnimated(position: .zero, bounds: .zero, opacity: Double(model), cornerRadius: 0)
        XCTAssertTrue(try XCTUnwrap(tracks).apply(at: time, to: &shown))
        return shown.opacity
    }

    func testBasicAnimationMovesBetweenItsEndsAndTheModel() throws {
        XCTAssertEqual(try opacity(tracks([basic()]), at: 1.25), 0.25, accuracy: 1e-9)
        XCTAssertEqual(try opacity(tracks([basic(from: nil)]), at: 1.5), 0.75, accuracy: 1e-9)
        XCTAssertEqual(try opacity(tracks([basic(to: nil, additive: false)]), at: 1.5), 0.25, accuracy: 1e-9)
        XCTAssertEqual(try opacity(tracks([basic(additive: true)]), at: 1.5), 1, accuracy: 1e-9)
    }

    func testUnsupportedAnimationsLeaveTheLayerUntracked() {
        XCTAssertNotNil(tracks([basic()]))
        XCTAssertNil(tracks([basic(), nil]))
        XCTAssertNil(tracks([basic(begin: 0)]))
        XCTAssertNil(tracks([basic(nil)]))
        XCTAssertNil(tracks([basic("shadowRadius")]))
        XCTAssertNil(tracks([basic(function: true)]))
        XCTAssertNil(tracks([basic(cumulative: true)]))
        XCTAssertNil(tracks([basic("transform.scale", additive: true)]))
        XCTAssertNil(tracks([basic(hasBy: true)]))
        XCTAssertNil(tracks([basic(from: nil, to: nil, hasBy: true)]))
        XCTAssertNil(tracks([basic(from: nil, to: nil, additive: true)]))
        XCTAssertNil(tracks([basic(from: "red")]))
        XCTAssertNil(tracks([basic(to: nil, additive: true)]))
        XCTAssertNil(tracks([Source(clock: .init(begin: 1, duration: 1), ease: nil, kind: .other)]))
    }

    func testSpringRejectsAnEaseAndStopsBouncingAtItsLimit() throws {
        XCTAssertNotNil(tracks([basic(stiffness: 100)]))
        XCTAssertNotNil(tracks([basic(ease: .init(), stiffness: 100)]))
        XCTAssertNil(tracks([basic(ease: .init(x1: 0.4, y1: 0, x2: 0.6, y2: 1), stiffness: 100)]))
        XCTAssertEqual(try opacity(tracks([basic(stiffness: 1)]), at: 1.5), 1 - 1.5 * exp(-0.5), accuracy: 1e-9)
    }

    func testAnimationsWithoutEndsShowTheModel() throws {
        let still = Source(clock: .init(begin: 1, duration: 1), ease: nil, kind: .transition)
        for source in [still, basic(from: nil, to: nil), basic("shadowRadius", from: nil, to: nil)] {
            XCTAssertEqual(try opacity(tracks([source]), at: 1.5), 0.5)
            var shown = GPUIAnimated(position: .zero, bounds: .zero, opacity: 0.5, cornerRadius: 0)
            XCTAssertFalse(try XCTUnwrap(tracks([source])).apply(at: 2.5, to: &shown))
        }
    }

    func testKeyframesNeedPlainValuesAndOrderedTimes() throws {
        let values: [Any] = [0.0, 1.0, 0.0]
        XCTAssertEqual(try opacity(tracks([keys(.init(values: values))]), at: 1.25), 0.5, accuracy: 1e-9)
        XCTAssertEqual(try opacity(tracks([keys(.init(values: values, mode: .discrete))]), at: 1.5), 1, accuracy: 1e-9)
        XCTAssertNil(tracks([keys(.init(values: values, mode: .smooth))]))
        XCTAssertNil(tracks([keys(.init(values: values, followsPath: true))]))
        XCTAssertNil(tracks([keys(.init(values: values, rotates: true))]))
        XCTAssertNil(tracks([keys(.init(values: nil))]))
        XCTAssertNil(tracks([keys(.init(values: [1.0]))]))
        XCTAssertNil(tracks([keys(.init(values: [0.0, "red"]))]))
        XCTAssertNil(tracks([keys(.init(values: values, times: [0, 1]))]))
    }

    func testGroupLendsItsDurationAndRejectsNestedGroups() throws {
        func group(_ children: [Source?], duration: Double = 2) -> Source {
            Source(clock: .init(begin: 1, duration: duration), ease: nil, kind: .group(children))
        }
        let child = basic(begin: 0, duration: 0)
        XCTAssertEqual(try opacity(tracks([group([child])]), at: 2), 0.5, accuracy: 1e-9)
        XCTAssertEqual(try opacity(tracks([group([child], duration: 0)]), at: 1.125), 0.5, accuracy: 1e-9)
        XCTAssertNotNil(tracks([group([])]))
        XCTAssertNil(tracks([group([nil])]))
        XCTAssertNil(tracks([group([group([child])])]))
    }

    private struct Looks: GPUILookValues {
        var shadow = true
        var opacity = 0.25

        func matrix(_ value: Any?) -> LoomTransform3D? { value.map { $0 as? LoomTransform3D } ?? .identity }
        func background(_ value: Any?) -> SIMD4<Double>? { value.map { $0 as? SIMD4<Double> } ?? SIMD4(1, 1, 1, 1) }
        func shadowOpacity(_ value: Any?) -> Double? { value.map { $0 as? Double } ?? opacity }
        func shadowBox(_ value: Any?) -> (rect: CGRect, corner: CGFloat)? { shadow ? value as? (rect: CGRect, corner: CGFloat) : nil }
        func picture(_ value: Any?) -> AnyObject? { value as? NSObject }
        func outline(_ value: Any?) -> GPUIOutline? { value as? GPUIOutline }
    }

    private func look(_ path: String, _ from: Any?, _ to: Any?, at time: Double = 1.25, _ looks: Looks = .init()) -> (tracks: Tracks, look: GPUIAnimatedLook)? {
        var look = GPUIAnimatedLook()
        guard let tracks = tracks([basic(path, from: from, to: to)], looks: looks), tracks.apply(at: time, to: &look) else { return nil }
        return (tracks, look)
    }

    func testLooksAreReadWithTheOwnValueOfTheLayer() throws {
        XCTAssertEqual(look("shadowOpacity", nil, 0.75)?.look, .init(shadowOpacity: 0.375))
        XCTAssertEqual(look("backgroundColor", SIMD4(0.0, 0, 0, 1), nil)?.look, .init(background: SIMD4(0.25, 0.25, 0.25, 1)))
        let small = (rect: CGRect(x: 0, y: 0, width: 4, height: 4), corner: CGFloat(1)), large = (rect: CGRect(x: 4, y: 0, width: 8, height: 4), corner: CGFloat(3))
        XCTAssertEqual(look("shadowPath", small, large)?.look, .init(shadowBox: SIMD4(1, 0, 5, 4), shadowCorner: 1.5))
        let picture = NSObject(), shown = try XCTUnwrap(look("contents", nil, picture, at: 1.75))
        XCTAssertTrue(shown.tracks.picture(shown.look) === picture)
        let outline = GPUIOutline([.init(verb: .move, first: CGPoint(x: 4, y: 0))]), moved = try XCTUnwrap(look("path", GPUIOutline([.init(verb: .move)]), outline))
        XCTAssertEqual(moved.tracks.outline(moved.look)?.commands, [.init(verb: .move, first: CGPoint(x: 1, y: 0))])
    }

    func testUnreadableLooksLeaveTheLayerUntracked() {
        let sharp = (rect: CGRect(x: 0, y: 0, width: 4, height: 4), corner: CGFloat(0)), round = (rect: sharp.rect, corner: CGFloat(2))
        XCTAssertNil(look("shadowOpacity", 0.5, "red"))
        XCTAssertNil(look("backgroundColor", "red", nil))
        XCTAssertNil(look("shadowPath", sharp, round))
        XCTAssertNil(look("shadowPath", round, round, .init(shadow: false)))
        XCTAssertNil(look("path", GPUIOutline([]), GPUIOutline([.init(verb: .move)])))
        XCTAssertNil(tracks([basic("backgroundColor", from: SIMD4(0.0, 0, 0, 1))]))
        XCTAssertNil(tracks([basic("backgroundColor", additive: true)]))
        XCTAssertNil(tracks([basic("shadowOpacity"), basic("shadowOpacity")], looks: Looks()))
    }

    func testMatricesTurnWhenTheyCannotBeReadPlainly() throws {
        var quarter = GPUIAnimated(position: .zero, bounds: .zero, opacity: 1, cornerRadius: 0)
        quarter.rotation = .pi / 2
        quarter.scale = SIMD2(3, 3)
        let turned = try XCTUnwrap(tracks([basic("transform", from: nil, to: quarter.matrix)], looks: Looks()))
        var shown = GPUIAnimated(position: .zero, bounds: .zero, opacity: 1, cornerRadius: 0)
        XCTAssertTrue(turned.apply(at: 1.5, to: &shown))
        XCTAssertEqual(shown.rotation, .pi / 4, accuracy: 1e-9)
        XCTAssertEqual(shown.scale.x, 2, accuracy: 1e-9)
        XCTAssertNil(tracks([basic("transform", from: nil, to: quarter.matrix)]))
    }

    private func shown(_ tracks: Tracks?, at time: Double) throws -> (look: GPUIAnimatedLook, opacity: Double, outline: [GPUIPathCommand]?) {
        var look = GPUIAnimatedLook()
        let tracks = try XCTUnwrap(tracks)
        XCTAssertTrue(tracks.apply(at: time, to: &look))
        return (look, try opacity(tracks, at: time), tracks.outline(look)?.commands)
    }

    func testAnimationsThatStayAreReadOnce() throws {
        let outlines = [0.0, 8, 4].map { GPUIOutline([.init(verb: .move, first: CGPoint(x: $0, y: 1))]) }
        let morph = Animation(Source(clock: .init(begin: 1, duration: 1), ease: nil, kind: .keys(.init(path: "path"), .init(values: outlines))))
        let picture = Animation(basic("contents", from: NSObject(), to: NSObject()))
        var last = tracks([morph, picture], after: nil, looks: Looks())
        for level in 1 ... 4 {
            let fade = Animation(basic(from: 0.0, to: Double(level)))
            let next = level % 2 == 0 ? [fade, morph, picture] : [picture, fade, morph]
            last = tracks(next, after: last, looks: Looks())
            let fresh = tracks(next.map(\.source), looks: Looks())
            for time in [1, 1.25, 1.75] {
                let kept = try shown(last, at: time), expected = try shown(fresh, at: time)
                XCTAssertEqual(kept.look, expected.look)
                XCTAssertEqual(kept.opacity, expected.opacity)
                XCTAssertEqual(kept.outline, expected.outline)
            }
            XCTAssertEqual(fade.reads, 1)
        }
        XCTAssertEqual([morph.reads, picture.reads], [1, 1])
    }

    func testAnimationsThatStartAtTheLayerAreReadAgain() throws {
        let shadow = Animation(basic("shadowOpacity", from: nil, to: 0.75)), turn = Animation(basic("transform", from: LoomTransform3D.identity, to: LoomTransform3D.identity))
        var last = tracks([shadow, turn], after: nil, looks: Looks())
        XCTAssertEqual(try shown(last, at: 1.5).look.shadowOpacity, 0.5)
        last = tracks([shadow, turn], after: last, looks: Looks(opacity: 0.05))
        XCTAssertEqual(try XCTUnwrap(shown(last, at: 1.5).look.shadowOpacity), 0.4, accuracy: 1e-9)
        XCTAssertEqual([shadow.reads, turn.reads], [2, 2])
    }

    func testAKeptLookStillExcludesASecondOne() {
        let first = Animation(basic("shadowOpacity")), second = Animation(basic("shadowOpacity"))
        let last = tracks([first], after: nil, looks: Looks())
        XCTAssertNil(tracks([first, second], after: last, looks: Looks()))
        XCTAssertNil(tracks([second, first], after: last, looks: Looks()))
        XCTAssertNil(tracks([first, nil], after: last, looks: Looks()))
    }
}
#endif

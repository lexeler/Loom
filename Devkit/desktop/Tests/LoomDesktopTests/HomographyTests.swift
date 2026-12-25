@testable import LoomDesktop
@testable import LoomRenderer
import LoomGeometry
import XCTest

final class HomographyTests: XCTestCase {
    private func turn(_ degrees: Double, x: CGFloat = 0, y: CGFloat = 1, z: CGFloat = 0, eye: Double, about: CGPoint = .zero) -> Homography {
        var m = LoomTransform3D.identity
        m.m34 = CGFloat(-1 / eye)
        let spin = Homography(m.rotatedBy(angle: CGFloat(degrees * .pi / 180), x: x, y: y, z: z))
        let (dx, dy) = (Double(about.x), Double(about.y))
        return Homography(.translation(-dx, -dy)).then(spin).then(Homography(.translation(dx, dy)))
    }

    private var some: [Homography] {
        [turn(50, eye: 300, about: CGPoint(x: 80, y: 50)), turn(-35, x: 1, y: 0.4, z: 0.2, eye: 500), turn(130, eye: 300, about: CGPoint(x: 80, y: 50)),
         turn(20, x: 1, y: 0, eye: 200, about: CGPoint(x: 0, y: 100)).then(Homography(Affine(a: -2, b: 0.3, c: 0.1, d: 1.5, tx: 40, ty: -30))), Homography(Affine(a: 0.6, b: 0.8, c: -0.8, d: 0.6, tx: 7, ty: 9))]
    }

    private let box = Area(left: 0, top: 0, right: 160, bottom: 100)

    func testNestedTurnsLandWhereCoreAnimationPutsThem() throws {
        let inner = turn(-50, eye: 300, about: CGPoint(x: 45, y: 25)), outer = turn(50, eye: 300, about: CGPoint(x: 80, y: 50))
        let whole = inner.then(Homography(.translation(30, 20))).then(outer).then(Homography(.translation(50, 50)))
        for (x, y, shown) in [(5.0, 5.0, (110.37072578476574, 75.0485638951108)), (80, 40, (142.05966607984485, 110.92254817324302)), (45, 25, (126.74449762652122, 94.93533738917846))] {
            let place = try XCTUnwrap(whole.apply(x, y)), back = try XCTUnwrap(whole.back(shown.0, shown.1))
            XCTAssertEqual(place.x, shown.0, accuracy: 1e-9)
            XCTAssertEqual(place.y, shown.1, accuracy: 1e-9)
            XCTAssertEqual(back.x, x, accuracy: 1e-9)
            XCTAssertEqual(back.y, y, accuracy: 1e-9)
        }
    }

    func testAnAffinePlaceStaysTheSame() throws {
        let flat = Affine(a: 0.5, b: 0.2, c: -0.1, d: 2, tx: 3, ty: 4), whole = Homography(flat)
        XCTAssertEqual(whole.affine, flat)
        XCTAssertEqual(try XCTUnwrap(whole.apply(10, 20)).x, flat.apply(10, 20).x)
        XCTAssertEqual(try XCTUnwrap(whole.apply(10, 20)).y, flat.apply(10, 20).y)
        XCTAssertNil(turn(10, eye: 500).affine)
        var doubled = whole
        (doubled.a, doubled.b, doubled.c, doubled.d, doubled.tx, doubled.ty, doubled.r) = (1, 0.4, -0.2, 4, 6, 8, 2)
        XCTAssertEqual(doubled.affine, flat)
    }

    func testTheInverseBringsEveryPointBack() throws {
        for place in some {
            for (x, y) in [(0.0, 0.0), (160, 0), (31, 77), (160, 100)] {
                let shown = try XCTUnwrap(place.apply(x, y)), back = try XCTUnwrap(place.back(shown.x, shown.y))
                XCTAssertEqual(back.x, x, accuracy: 1e-7)
                XCTAssertEqual(back.y, y, accuracy: 1e-7)
            }
        }
        XCTAssertNil(turn(90, eye: 300).inverse)
        XCTAssertNil(Homography(.scale(0, 1)).inverse)
        XCTAssertNotNil(Homography(.scale(1e-4, 1e-4)).inverse)
        XCTAssertNotNil(turn(89.9, eye: 300).inverse)
    }

    func testAPointBehindTheEyeHasNoPlace() throws {
        let close = turn(70, eye: 60, about: CGPoint(x: 80, y: 50))
        XCTAssertNil(close.apply(0, 50))
        XCTAssertNotNil(close.apply(120, 50))
        let horizon = try XCTUnwrap(close.apply(160, 50)), beyond = (x: horizon.x + 400, y: 50.0)
        XCTAssertNil(close.back(beyond.x, beyond.y))
        XCTAssertNil(close.seen(Area(left: 0, top: 0, right: 10, bottom: 100), in: Area(left: -1e4, top: -1e4, right: 1e4, bottom: 1e4)))
    }

    func testOnlyATurnedOrMirroredViewFacesAway() {
        XCTAssertFalse(turn(50, eye: 300).facesAway)
        XCTAssertTrue(turn(130, eye: 300).facesAway)
        XCTAssertTrue(Homography(.scale(-1, 1)).facesAway)
        XCTAssertFalse(turn(130, eye: 300).then(Homography(.scale(-1, 1))).facesAway)
    }

    func testTheSeenPartHoldsEverySeenPoint() throws {
        let window = Area(left: 20, top: 10, right: 140, bottom: 90)
        for place in some + [turn(70, eye: 60, about: CGPoint(x: 80, y: 50))] {
            var inner = [Double.infinity, .infinity, -.infinity, -.infinity], outer = inner
            for i in 0...320 {
                for j in 0...200 {
                    guard let p = place.apply(Double(i) / 2, Double(j) / 2), p.x >= window.left, p.x <= window.right, p.y >= window.top, p.y <= window.bottom else { continue }
                    let (x, y) = (Double(i) / 2, Double(j) / 2)
                    inner = [min(inner[0], x), min(inner[1], y), max(inner[2], x), max(inner[3], y)]
                    outer = [min(outer[0], p.x), min(outer[1], p.y), max(outer[2], p.x), max(outer[3], p.y)]
                }
            }
            let seen = try XCTUnwrap(place.seen(box, in: window))
            for (found, sampled, margin) in [([seen.part.left, seen.part.top, seen.part.right, seen.part.bottom], inner, 0.51), ([seen.shown.left, seen.shown.top, seen.shown.right, seen.shown.bottom], outer, 2)] {
                for i in 0..<4 {
                    XCTAssertEqual(found[i], sampled[i], accuracy: margin)
                    XCTAssertTrue(i < 2 ? found[i] <= sampled[i] + 1e-9 : found[i] >= sampled[i] - 1e-9)
                }
            }
        }
        XCTAssertNil(some[0].seen(box, in: Area(left: 500, top: 0, right: 600, bottom: 100)))
        XCTAssertNil(some[0].seen(.nowhere, in: window))
        let whole = try XCTUnwrap(some[0].seen(box, in: .everywhere))
        XCTAssertEqual(whole.part.width, 160)
        XCTAssertEqual(whole.part.height, 100)
    }

    func testTheStretchOfTheCornersIsNearTheLargestOfAllPoints() {
        let worst = turn(145, x: -0.74, y: 0.147, z: -0.656, eye: 150, about: CGPoint(x: 80, y: 50))
        for place in some + [worst] {
            var most = 0.0
            for i in 0...160 {
                for j in 0...100 {
                    let (x, y, h) = (Double(i), Double(j), 1e-5)
                    guard let p = place.apply(x, y), let right = place.apply(x + h, y), let below = place.apply(x, y + h) else { continue }
                    most = max(most, hypot(right.x - p.x, right.y - p.y) / h, hypot(below.x - p.x, below.y - p.y) / h)
                }
            }
            XCTAssertEqual(place.stretch(box), most, accuracy: most * 0.02)
        }
    }

    func testTwoBendsAreAppliedOneAfterTheOther() throws {
        let flat = Affine(a: 0.8, b: 0.1, c: 0, d: 0.9, tx: 3, ty: 4), t = Affine.translation(20, 10)
        var tilt = Homography(), turn = Homography()
        (tilt.p, turn.q) = (0.002, -0.003)
        let bend = try XCTUnwrap(Homography.bend(flat, tilt, before: t, turn))
        let drawn = try XCTUnwrap(Homography(flat.then(t)).then(bend).apply(30, 20)), wanted = try XCTUnwrap(tilt.then(Homography(t)).then(turn).apply(30, 20))
        XCTAssertEqual(drawn.x, wanted.x, accuracy: 1e-9)
        XCTAssertEqual(drawn.y, wanted.y, accuracy: 1e-9)
    }

    func testThePartBehindTheEyeIsNotSeen() throws {
        var deep = Homography()
        deep.p = -0.02
        let seen = try XCTUnwrap(deep.seen(Area(left: 0, top: -10, right: 100, bottom: 10), in: Area(left: -1e9, top: -1e9, right: 1e9, bottom: 1e9)))
        XCTAssertEqual(seen.part.right, 50, accuracy: 0.01)
        XCTAssertGreaterThan(seen.shown.right, 1e6)
    }
}

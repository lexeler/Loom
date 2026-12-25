import XCTest
import LoomCoreAnimation
import LoomGeometry

final class FollowedMotionTests: XCTestCase {
    private let beside = LoomFollowGeometry(scaleX: 1, scaleY: 1, pivot: CGPoint(x: 30, y: -20))
    private let flipped = LoomFollowGeometry(scaleX: 1, scaleY: -1, pivot: CGPoint(x: 30, y: -20))

    private func apply(_ t: LoomTransform3D, to point: CGPoint) -> CGPoint {
        CGPoint(x: point.x * t.m11 + point.y * t.m21 + t.m41, y: point.x * t.m12 + point.y * t.m22 + t.m42)
    }

    private func assertPoint(_ point: CGPoint, _ x: CGFloat, _ y: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(point.x, x, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(point.y, y, accuracy: 1e-9, file: file, line: line)
    }

    private func degrees(_ values: Double...) -> [Double] { values.map { $0 * .pi / 180 } }

    func testTheSpaceBetweenTwoLayersIsReadFromFourConvertedPoints() {
        let geometry = LoomFollowGeometry(origin: CGPoint(x: 10, y: 200), unitX: CGPoint(x: 12, y: 200), unitY: CGPoint(x: 10, y: 199),
                                          source: CGPoint(x: 60, y: 150), follower: CGPoint(x: 45, y: 170))
        XCTAssertEqual(geometry, LoomFollowGeometry(scaleX: 2, scaleY: -1, pivot: CGPoint(x: 15, y: -20)))
    }

    func testAScaledSourceMovesItsFollowerTowardsTheSharedCentre() {
        let half = beside.scaled(x: 0.5, y: 0.5)
        assertPoint(apply(half, to: beside.pivot), 30, -20)
        assertPoint(apply(half, to: .zero), 15, -10)
        assertPoint(apply(half, to: CGPoint(x: 40, y: 0)), 35, -10)
        assertPoint(apply(beside.scaled(x: 2, y: 1), to: CGPoint(x: 40, y: 10)), 50, 10)
    }

    func testAScaleIsMeasuredAgainstTheScaleTheSourceRestsAt() {
        XCTAssertEqual(beside.scaled(to: 3, from: 2, x: true, y: true), beside.scaled(x: 1.5, y: 1.5))
        XCTAssertEqual(beside.scaled(to: 3, from: 0, x: true, y: true), beside.scaled(x: 3, y: 3))
        XCTAssertEqual(beside.scaled(to: 3, from: 2, x: true, y: false), beside.scaled(x: 1.5, y: 1))
        XCTAssertEqual(beside.scaled(to: 3, from: 2, x: false, y: true), beside.scaled(x: 1, y: 1.5))
        XCTAssertTrue(beside.scaled(to: 2, from: 2, x: true, y: true).isIdentity)
    }

    func testATurnOfTheSourceSwingsItsFollowerAroundTheSourceCentre() {
        let quarter = beside.turned(by: .pi / 2)
        assertPoint(apply(quarter, to: beside.pivot), 30, -20)
        assertPoint(apply(quarter, to: .zero), 10, -50)
        assertPoint(apply(quarter, to: CGPoint(x: 1, y: 0)), 10, -49)
        XCTAssertTrue(beside.turned(by: 0).isIdentity)
    }

    func testATurnRunsTheOtherWayInASpaceThatIsFlippedOnOneAxis() {
        assertPoint(apply(flipped.turned(by: .pi / 2), to: .zero), 50, 10)
        XCTAssertEqual(flipped.turned(by: 0.3), beside.turned(by: -0.3))
        let both = LoomFollowGeometry(scaleX: -1, scaleY: -1, pivot: beside.pivot)
        XCTAssertEqual(both.turned(by: 0.3), beside.turned(by: 0.3))
    }

    func testAMoveInsideAMatrixIsScaledIntoTheSpaceOfTheFollower() {
        let geometry = LoomFollowGeometry(scaleX: 2, scaleY: -1, pivot: CGPoint(x: 30, y: -20))
        let moved = geometry.relative(LoomTransform3D.identity.translatedBy(x: 5, y: 7, z: 0))
        XCTAssertEqual(moved, LoomTransform3D.identity.translatedBy(x: 10, y: -7, z: 0))
        let shrunk = LoomTransform3D(affine: LoomTransform(a: 0.5, b: 0, c: 0, d: 0.5, tx: 0, ty: 20))
        assertPoint(apply(geometry.relative(shrunk), to: .zero), 15, -30)
    }

    func testRepeatedMotionIsFollowedOnlyOnTheViewItself() {
        XCTAssertTrue(LoomFollowRule.follows(repeats: 0, stays: false, own: false))
        XCTAssertTrue(LoomFollowRule.follows(repeats: 1, stays: false, own: false))
        XCTAssertFalse(LoomFollowRule.follows(repeats: 2, stays: false, own: false))
        XCTAssertFalse(LoomFollowRule.follows(repeats: 0, stays: true, own: false))
        XCTAssertTrue(LoomFollowRule.follows(repeats: .infinity, stays: true, own: true))
    }

    func testOffsetsAreMeasuredFromWhereTheSourceRests() {
        XCTAssertEqual(flipped.offset(12, from: 2, along: .x), 10)
        XCTAssertEqual(flipped.offset(12, from: 2, along: .y), -10)
        XCTAssertEqual([LoomFollowAxis.x, .y].map(\.keyPath), ["position.x", "position.y"])
        XCTAssertEqual([LoomFollowAxis.x, .y].map(\.suffix), [".x", ".y"])
        XCTAssertEqual([LoomFollowAxis.x, .y].map { $0.value(of: CGPoint(x: 3, y: 4)) }, [3, 4])
    }

    func testAFrameThatGrowsFromItsTopLeftCornerLeavesTheFollowerInPlace() {
        var move = LoomFollowedMove()
        move.add(position: CGPoint(x: 50, y: 25), to: CGPoint(x: 100, y: 50))
        XCTAssertEqual(move.offset, CGPoint(x: -50, y: -25))
        move.add(bounds: CGRect(x: 0, y: 0, width: 100, height: 50), to: CGRect(x: 0, y: 0, width: 200, height: 100), anchor: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(move.offset, .zero)
        XCTAssertTrue(move.startOffsets(in: beside).isEmpty)
    }

    func testAViewThatIsResizedWithItsLayerKeepsTheMoveOfTheCentre() {
        let from = CGRect(x: 0, y: 0, width: 100, height: 50), to = CGRect(x: 0, y: 0, width: 200, height: 100)
        var centred = LoomFollowedMove()
        centred.add(position: CGPoint(x: 50, y: 25), to: CGPoint(x: 100, y: 50))
        centred.add(bounds: from, to: to, anchor: CGPoint(x: 0.5, y: 0.5), aboutCenter: true)
        XCTAssertEqual(centred.offset, CGPoint(x: -50, y: -25))
        var cornered = LoomFollowedMove()
        cornered.add(bounds: from, to: to, anchor: CGPoint(x: 0, y: 1), aboutCenter: true)
        XCTAssertEqual(cornered.offset, CGPoint(x: -50, y: 25))
    }

    func testAScrolledOriginMovesTheFollowerTheOtherWay() {
        var move = LoomFollowedMove()
        move.add(bounds: CGRect(x: 10, y: 40, width: 100, height: 50), to: CGRect(x: 0, y: 0, width: 100, height: 50), anchor: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(move.offset, CGPoint(x: -10, y: -40))
    }

    func testAMoveIsSplitIntoTheAxesThatReallyMove() {
        var move = LoomFollowedMove()
        move.add(position: CGPoint(x: 10.009, y: 5), to: CGPoint(x: 10, y: 25))
        let steps = move.startOffsets(in: flipped)
        XCTAssertEqual(steps.map(\.axis), [.y])
        XCTAssertEqual(steps.map(\.offset), [20])
        let stretched = move.startOffsets(in: LoomFollowGeometry(scaleX: 2, scaleY: 1, pivot: .zero))
        XCTAssertEqual(stretched.map(\.axis), [.x, .y])
        XCTAssertEqual(stretched[0].offset, 0.018, accuracy: 1e-9)
        XCTAssertEqual(stretched[1].offset, -20)
    }

    func testALinearTurnIsSampledEveryFourDegreesAndAtLeastTwice() throws {
        let slow = try XCTUnwrap(LoomFollowedTurn(degrees(0, 3), times: nil, from: 0, curves: []))
        XCTAssertEqual(slow.times, [0, 0.5, 1])
        for (angle, expected) in zip(slow.angles, degrees(0, 1.5, 3)) { XCTAssertEqual(angle, expected, accuracy: 1e-12) }
        XCTAssertEqual(LoomFollowedTurn(degrees(0, 45), times: nil, from: 0, curves: [(0, 0, 1, 1)])?.angles.count, 13)
        XCTAssertEqual(LoomFollowedTurn(degrees(0, 46), times: nil, from: 0, curves: [(0, 0, 1, 1)])?.angles.count, 14)
        XCTAssertEqual(LoomFollowedTurn(degrees(0, -46), times: nil, from: 0, curves: [])?.angles.count, 14)
        XCTAssertEqual(LoomFollowedTurn(degrees(0, 720), times: nil, from: 0, curves: [])?.angles.count, 49)
    }

    func testAnEasedTurnIsSampledAtLeastEightTimesAlongItsCurve() throws {
        let turn = try XCTUnwrap(LoomFollowedTurn([0, 0.1], times: nil, from: 0, curves: [(0.42, 0, 0.58, 1)]))
        XCTAssertEqual(turn.times, [0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875, 1])
        XCTAssertEqual(turn.angles[2], 0.0129, accuracy: 1e-4)
        XCTAssertEqual(turn.angles[4], 0.05, accuracy: 1e-9)
        XCTAssertEqual(turn.angles[6], 0.0871, accuracy: 1e-4)
        XCTAssertEqual(turn.angles[8], 0.1, accuracy: 1e-12)
    }

    func testAPauseBetweenTwoTurnsIsOneStep() throws {
        let turn = try XCTUnwrap(LoomFollowedTurn([0.2, 0.2, 0.2], times: [0, 0.25, 1], from: 0, curves: [(0.42, 0, 0.58, 1)]))
        XCTAssertEqual(turn.times, [0, 0.25, 1])
        XCTAssertEqual(turn.angles, [0.2, 0.2, 0.2])
    }

    func testEveryStretchUsesItsOwnTimesAndTheLastCurveIsReused() throws {
        let turn = try XCTUnwrap(LoomFollowedTurn([0, 0.1, 0, 0.1], times: [0, 0.2, 0.6, 1], from: 0, curves: [(0, 0, 1, 1), (0.42, 0, 0.58, 1)]))
        XCTAssertEqual(turn.times.count, 1 + 2 + 8 + 8)
        XCTAssertEqual(turn.times[1], 0.1, accuracy: 1e-12)
        XCTAssertEqual(turn.times[2], 0.2, accuracy: 1e-12)
        XCTAssertEqual(turn.times[6], 0.4, accuracy: 1e-12)
        XCTAssertEqual(turn.times[14], 0.8, accuracy: 1e-12)
        XCTAssertEqual(turn.angles[1], 0.05, accuracy: 1e-12)
        XCTAssertEqual(turn.angles[4], 0.0871, accuracy: 1e-4)
        XCTAssertEqual(turn.angles[12], 0.0129, accuracy: 1e-4)
    }

    func testTimesThatDoNotFitTheStopsAreSpreadEvenly() {
        XCTAssertEqual(LoomFollowedTurn([1, 1, 1], times: [0, 1], from: 0, curves: [])?.times, [0, 0.5, 1])
        XCTAssertEqual(LoomFollowedTurn([1, 1, 1], times: nil, from: 0, curves: [])?.times, [0, 0.5, 1])
        XCTAssertEqual(LoomFollowedTurn([1, 1, 1], times: [0.25, 0.5, 0.75], from: 0, curves: [])?.times, [0.25, 0.5, 0.75])
    }

    func testAnglesAreMeasuredFromTheAngleTheSourceRestsAt() throws {
        let turn = try XCTUnwrap(LoomFollowedTurn([1, 0.5], times: nil, from: 0.5, curves: []))
        XCTAssertEqual(turn.angles.first, 0.5)
        XCTAssertEqual(turn.angles.last, 0)
        XCTAssertNil(LoomFollowedTurn([1], times: [0], from: 0, curves: []))
        XCTAssertNil(LoomFollowedTurn([], times: nil, from: 0, curves: []))
    }

    func testOnlyAPlainMoveHasACountermove() throws {
        let move = LoomTransform3D.identity.translatedBy(x: 12, y: -8, z: 0)
        XCTAssertEqual(try XCTUnwrap(move.countermove(flipped: true)), LoomTransform3D.identity.translatedBy(x: -12, y: -8, z: 0))
        XCTAssertEqual(try XCTUnwrap(move.countermove(flipped: false)), LoomTransform3D.identity.translatedBy(x: -12, y: 8, z: 0))
        XCTAssertNil(move.scaledBy(x: 2, y: 1, z: 1).countermove(flipped: true))
        XCTAssertNil(move.scaledBy(x: 1, y: 2, z: 1).countermove(flipped: true))
        XCTAssertNil(move.rotatedBy(angle: 0.1, x: 0, y: 0, z: 1).countermove(flipped: true))
    }

    func testAMatrixWithATurnDepthOrPerspectiveIsNotAScaleAndAMove() {
        let plain = LoomTransform3D(affine: LoomTransform(a: 2, b: 0, c: 0, d: 3, tx: 4, ty: 5))
        XCTAssertTrue(plain.onlyScalesAndMoves)
        XCTAssertFalse(plain.onlyMoves)
        let others: [WritableKeyPath<LoomTransform3D, CGFloat>] = [\.m12, \.m13, \.m14, \.m21, \.m23, \.m24, \.m31, \.m32, \.m33, \.m34, \.m43, \.m44]
        for entry in others {
            var changed = plain
            changed[keyPath: entry] += 0.5
            XCTAssertFalse(changed.onlyScalesAndMoves)
        }
    }
}

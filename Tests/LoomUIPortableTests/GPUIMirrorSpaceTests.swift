import Foundation
import LoomGeometry
@testable import LoomUI
import XCTest

final class GPUIMirrorSpaceTests: XCTestCase {
    private func layer(_ change: (inout GPUILayerGeometry) -> Void = { _ in }) -> GPUILayerGeometry {
        var geometry = GPUILayerGeometry()
        geometry.bounds = CGRect(x: 0, y: 0, width: 100, height: 40)
        geometry.position = CGPoint(x: 70, y: 50)
        change(&geometry)
        return geometry
    }

    private func assertEqual(_ a: CGRect, _ b: CGRect, line: UInt = #line) {
        for (x, y) in [(a.minX, b.minX), (a.minY, b.minY), (a.width, b.width), (a.height, b.height)] {
            XCTAssertEqual(x, y, accuracy: 1e-9, line: line)
        }
    }

    private func assertEqual(_ a: CGAffineTransform, _ b: CGAffineTransform, line: UInt = #line) {
        for (x, y) in [(a.a, b.a), (a.b, b.b), (a.c, b.c), (a.d, b.d), (a.tx, b.tx), (a.ty, b.ty)] {
            XCTAssertEqual(x, y, accuracy: 1e-9, line: line)
        }
    }

    func testAPlainLayerIsPlacedByItsAnchor() {
        let space = GPUIMirrorSpace(local: CGAffineTransform(scaleX: 2, y: 2), clip: .zero)
        let child = space.child(layer(), of: GPUILayerGeometry())
        assertEqual(child.space.rect(CGRect(x: 0, y: 0, width: 100, height: 40)), CGRect(x: 40, y: 60, width: 200, height: 80))
        XCTAssertFalse(child.facesAway)
        XCTAssertTrue(child.space.flipped)
    }

    func testAFlippedLayerTurnsItsContentOver() {
        let child = GPUIMirrorSpace(clip: .zero).child(layer { $0.isFlipped = true }, of: GPUILayerGeometry()).space
        XCTAssertFalse(child.flipped)
        assertEqual(child.rect(CGRect(x: 0, y: 0, width: 100, height: 10)), CGRect(x: 20, y: 60, width: 100, height: 10))
        XCTAssertTrue(GPUIMirrorSpace.isAligned(child.upright))
    }

    func testAffineAndProjectedPathsAgree() {
        let turned = LoomTransform3D(rotationAngle: 0.4, x: 0, y: 0, z: 1).scaledBy(x: 1.5, y: 0.5, z: 1)
        for flips in [false, true] {
            let own = layer { $0.transform = turned; $0.isFlipped = flips }
            let affine = GPUIMirrorSpace(clip: .zero).child(own, of: GPUILayerGeometry()).space.local
            var container = GPUILayerGeometry()
            container.isTransformLayer = true
            let below = GPUIMirrorSpace(clip: .zero).child(container, of: GPUILayerGeometry()).space
            XCTAssertNotNil(below.projection)
            assertEqual(affine, below.child(own, of: GPUILayerGeometry()).space.local)
        }
    }

    func testAPlainLayerIsPlacedLikeOneInAProjectedSpace() {
        var container = GPUILayerGeometry()
        container.isTransformLayer = true
        for (flipped, flips) in [(true, false), (true, true), (false, false), (false, true)] {
            let outer = GPUIMirrorSpace(local: CGAffineTransform(a: 1.5, b: 0.5, c: -0.25, d: 2, tx: 7, ty: -3), surface: CGAffineTransform(translationX: 4, y: 9),
                                        clip: CGRect(x: 1, y: 2, width: 30, height: 40), flipped: flipped)
            let own = layer { $0.bounds.origin = CGPoint(x: 5, y: -8); $0.anchor = CGPoint(x: 0.2, y: 0.7); $0.isFlipped = flips }
            let plain = outer.child(own, of: GPUILayerGeometry()).space
            let projected = outer.child(container, of: GPUILayerGeometry()).space.child(own, of: GPUILayerGeometry()).space
            assertEqual(plain.local, projected.local)
            for space in [plain, projected] {
                XCTAssertEqual(space.surface, outer.surface)
                XCTAssertEqual(space.clip, outer.clip)
                XCTAssertEqual(space.flipped, flipped != flips)
                XCTAssertNil(space.projection)
            }
        }
    }

    func testAOneSidedLayerTurnedAroundFacesAway() {
        for (angle, away) in [(0.2, false), (3.0, true)] {
            let own = layer { $0.transform = LoomTransform3D(rotationAngle: angle, x: 0, y: 1, z: 0); $0.isDoubleSided = false }
            XCTAssertEqual(GPUIMirrorSpace(clip: .zero).child(own, of: GPUILayerGeometry()).facesAway, away)
        }
    }

    func testPerspectiveOfTheParentShrinksADistantLayer() {
        var parent = GPUILayerGeometry()
        parent.bounds = CGRect(x: 0, y: 0, width: 140, height: 100)
        parent.sublayerTransform.m34 = -1 / 500
        let child = GPUIMirrorSpace(clip: .zero).child(layer { $0.zPosition = -500 }, of: parent).space
        assertEqual(child.rect(CGRect(x: 0, y: 0, width: 100, height: 40)), CGRect(x: 45, y: 40, width: 50, height: 20))
    }

    func testAnIdentityTransformIsNotStored() {
        var geometry = layer { $0.transform.m41 = 5; $0.sublayerTransform.m34 = 1 }
        XCTAssertFalse(geometry.transformIsIdentity || geometry.sublayerTransformIsIdentity)
        geometry.transform = .identity
        geometry.sublayerTransform = .identity
        XCTAssertTrue(geometry.transformIsIdentity && geometry.sublayerTransformIsIdentity)
    }
}

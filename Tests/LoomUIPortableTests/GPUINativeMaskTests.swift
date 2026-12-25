import Foundation
import XCTest
@testable import LoomUI

final class GPUINativeMaskTests: XCTestCase {
    private final class Layer {
        let id: Int
        var frame = CGRect.zero
        weak var parent: Layer?
        var mask: Layer?
        var holes: [Layer] = []

        init(_ id: Int) { self.id = id }
    }

    private final class Backend: GPUINativeMaskBackend {
        let layer = Layer(0)
        var bounds = CGRect.zero
        var position = CGPoint.zero
        var operations: [String] = []
        var next = 10
        var frame: CGRect { layer.frame }
        var holes: [Layer] { layer.holes }
        var owner: Layer? { layer.parent }

        func resize(bounds: CGRect, position: CGPoint) {
            operations.append("resize")
            self.bounds = bounds
            self.position = position
            layer.frame = CGRect(origin: CGPoint(x: position.x - bounds.width / 2, y: position.y - bounds.height / 2), size: bounds.size)
        }

        func addHole() -> Layer {
            let hole = Layer(next)
            next += 1
            operations.append("add \(hole.id)")
            layer.holes.append(hole)
            return hole
        }

        func removeHole(_ hole: Layer) {
            operations.append("remove \(hole.id)")
            layer.holes.removeAll { $0 === hole }
        }

        func place(_ hole: Layer, at frame: CGRect) {
            operations.append("place \(hole.id)")
            hole.frame = frame
        }

        func isAttached(to root: Layer) -> Bool { root.mask === layer }

        func attach(to root: Layer) {
            operations.append("attach \(root.id)")
            layer.parent = root
            root.mask = layer
        }

        func detach(from root: Layer) {
            operations.append("detach \(root.id)")
            root.mask = nil
            layer.parent = nil
        }

        func edit() { operations.append("edit") }
    }

    private let bounds = CGRect(x: -3.5, y: 4.25, width: 80, height: 60)
    private let first = CGRect(x: 2.25, y: -1, width: 9, height: 4.5)
    private let second = CGRect(x: 7, y: 8, width: 0, height: 12)

    func testGeometryAndEmptyFirstFrameOnlyEditWhenNeeded() {
        let backend = Backend(), root = Layer(1)
        var mask = GPUINativeMask(backend)

        mask.apply([], to: root, bounds: bounds, edit: backend.edit)
        XCTAssertEqual(backend.operations, ["edit", "resize", "edit", "edit", "attach 1"])
        XCTAssertEqual(backend.frame, bounds)
        XCTAssertEqual(backend.bounds, bounds)
        XCTAssertEqual(backend.position, CGPoint(x: bounds.midX, y: bounds.midY))
        XCTAssertTrue(root.mask === backend.layer)
        XCTAssertTrue(backend.holes.isEmpty)

        backend.operations.removeAll()
        mask.apply([], to: root, bounds: bounds, edit: backend.edit)
        XCTAssertTrue(backend.operations.isEmpty)

        let resized = CGRect(x: -6, y: 12, width: 140, height: 30)
        mask.apply([], to: root, bounds: resized, edit: backend.edit)
        XCTAssertEqual(backend.operations, ["edit", "resize"])
        XCTAssertEqual(backend.frame, resized)
        XCTAssertEqual(backend.position, CGPoint(x: resized.midX, y: resized.midY))
    }

    func testHolesKeepTheirIdentityOrderAndExactFrames() {
        let backend = Backend(), root = Layer(1)
        var mask = GPUINativeMask(backend)

        mask.apply([first, second], to: root, bounds: bounds, edit: backend.edit)
        let kept = backend.holes
        XCTAssertEqual(kept.count, 2)
        XCTAssertEqual(kept.map(\.frame), [first, second])

        backend.operations.removeAll()
        mask.apply([second, first], to: root, bounds: bounds, edit: backend.edit)
        XCTAssertEqual(backend.operations, ["edit", "place 10", "place 11"])
        XCTAssertTrue(backend.holes[0] === kept[0])
        XCTAssertTrue(backend.holes[1] === kept[1])
        XCTAssertEqual(backend.holes.map(\.frame), [second, first])

        backend.operations.removeAll()
        mask.apply([second, first, first], to: root, bounds: bounds, edit: backend.edit)
        XCTAssertEqual(backend.operations, ["edit", "add 12", "place 10", "place 11", "place 12"])
        XCTAssertTrue(backend.holes[0] === kept[0])
        XCTAssertTrue(backend.holes[1] === kept[1])
        XCTAssertEqual(backend.holes.map(\.frame), [second, first, first])

        backend.operations.removeAll()
        mask.apply([first], to: root, bounds: bounds, edit: backend.edit)
        XCTAssertEqual(backend.operations, ["edit", "remove 12", "remove 11", "place 10"])
        XCTAssertTrue(backend.holes[0] === kept[0])
        XCTAssertEqual(backend.holes.map(\.frame), [first])

        backend.operations.removeAll()
        mask.apply([], to: root, bounds: bounds, edit: backend.edit)
        XCTAssertEqual(backend.operations, ["edit", "remove 10"])
        XCTAssertTrue(backend.holes.isEmpty)
    }

    func testRemoveAndReattachPreserveHolesWithoutRemovingAForeignMask() {
        let backend = Backend(), root = Layer(1), other = Layer(2)
        var mask = GPUINativeMask(backend)
        mask.apply([first], to: root, bounds: bounds, edit: backend.edit)
        let hole = backend.holes[0]

        backend.operations.removeAll()
        mask.remove()
        XCTAssertEqual(backend.operations, ["detach 1"])
        XCTAssertNil(root.mask)
        mask.remove()
        XCTAssertEqual(backend.operations, ["detach 1"])

        backend.operations.removeAll()
        mask.apply([first], to: other, bounds: bounds, edit: backend.edit)
        XCTAssertEqual(backend.operations, ["edit", "attach 2"])
        XCTAssertTrue(other.mask === backend.layer)
        XCTAssertTrue(backend.holes[0] === hole)

        let foreign = Layer(3)
        other.mask = foreign
        backend.operations.removeAll()
        mask.remove()
        XCTAssertTrue(other.mask === foreign)
        XCTAssertTrue(backend.operations.isEmpty)

        mask.apply([first], to: other, bounds: bounds, edit: backend.edit)
        XCTAssertEqual(backend.operations, ["edit", "attach 2"])
        XCTAssertTrue(other.mask === backend.layer)
        XCTAssertTrue(backend.holes[0] === hole)
    }
}

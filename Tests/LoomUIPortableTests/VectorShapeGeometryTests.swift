import Foundation
import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class VectorShapeGeometryTests: XCTestCase {
    private let dashed: (node: VectorNode, content: VectorContent) = {
        var node = VectorNode(), content = VectorContent()
        node.strokeWidth = 3
        node.miter = 5
        node.dashStart = 1
        node.dashCount = 2
        node.dashOffset = 1.5
        content.dashes = [9, 1, 2.5, 7]
        return (node, content)
    }()

    private func style(_ t: CGAffineTransform = CGAffineTransform(scaleX: 2, y: 2), dash: [NSNumber]? = nil, dashPhase: CGFloat = 0) -> VectorStrokeStyle? {
        VectorStrokeStyle(dashed.node, in: dashed.content, transform: t, dash: dash, dashPhase: dashPhase)
    }

    func testAStrokeGrowsWithTheDrawing() throws {
        let doubled = try XCTUnwrap(style())
        XCTAssertEqual(doubled.width, 6)
        XCTAssertEqual(doubled.miterLimit, 5)
        XCTAssertEqual(doubled.dash, [2, 5])
        XCTAssertEqual(doubled.dashPhase, 3)
        let turned = try XCTUnwrap(style(CGAffineTransform(rotationAngle: 0.5).concatenating(CGAffineTransform(scaleX: -2, y: 2))))
        XCTAssertEqual(turned.width, 6, accuracy: 1e-9)
    }

    func testDashesOfTheModifierReplaceTheOwnOnesAndKeepTheirSize() throws {
        let replaced = try XCTUnwrap(style(dash: [4, 1], dashPhase: 7))
        XCTAssertEqual(replaced.dash, [4, 1])
        XCTAssertEqual(replaced.dashPhase, 7)
        XCTAssertEqual(try XCTUnwrap(style(dashPhase: 7)).dashPhase, 3, "a phase without dashes changes nothing")
        let plain = try XCTUnwrap(VectorStrokeStyle(VectorNode(), in: VectorContent(), transform: .identity, dash: nil, dashPhase: 7))
        XCTAssertNil(plain.dash)
        XCTAssertEqual(plain.dashPhase, 0)
    }

    func testAStrokeNeedsTheSameScaleOnBothAxes() {
        XCTAssertNil(style(CGAffineTransform(scaleX: 2, y: 3)))
        XCTAssertNil(style(CGAffineTransform(scaleX: 1, y: 1.001)))
        XCTAssertNotNil(style(CGAffineTransform(scaleX: 1, y: 1.00005)))
        XCTAssertNil(style(CGAffineTransform(a: 1, b: 0, c: 0.6, d: 0.8, tx: 0, ty: 0)), "skewed")
        XCTAssertNil(style(CGAffineTransform(scaleX: 0, y: 0)))
    }

    func testCornersReachFartherThanTheHalfWidth() throws {
        let doubled = try XCTUnwrap(style())
        XCTAssertEqual(doubled.reach(mitered: true), 15)
        XCTAssertEqual(doubled.reach(mitered: false), 3 * CGFloat(2).squareRoot(), accuracy: 1e-9)
        var blunt = VectorNode()
        blunt.strokeWidth = 4
        blunt.miter = 1
        let short = try XCTUnwrap(VectorStrokeStyle(blunt, in: VectorContent(), transform: .identity, dash: nil, dashPhase: 0))
        XCTAssertEqual(short.reach(mitered: true), 2 * CGFloat(2).squareRoot(), accuracy: 1e-9)
    }

    func testInkOutsideTheFrameIsNoticed() {
        let frame = CGRect(x: 0, y: 0, width: 20, height: 10)
        func ink(_ change: (inout VectorInk) -> Void) -> Bool {
            var ink = VectorInk()
            change(&ink)
            return ink.overflows(frame)
        }
        XCTAssertFalse(ink { _ in })
        XCTAssertFalse(ink { $0.add(fill: frame) })
        XCTAssertFalse(ink { $0.add(fill: frame.offsetBy(dx: 0.005, dy: 0)) })
        XCTAssertTrue(ink { $0.add(fill: frame.offsetBy(dx: 0.02, dy: 0)) })
        let line = CGRect(x: 4, y: 5, width: 10, height: 0)
        XCTAssertFalse(ink { $0.add(stroke: line, reach: 4) })
        XCTAssertTrue(ink { $0.add(stroke: line, reach: 4.5) })
        XCTAssertTrue(ink { $0.add(stroke: line.offsetBy(dx: 0, dy: 1), reach: 4.5) })
        XCTAssertTrue(ink {
            $0.add(fill: frame.offsetBy(dx: 0, dy: 3))
            $0.add(fill: line)
            $0.add(stroke: line, reach: 1)
        })
    }

    private func appendRect(_ rect: CGRect, into content: inout VectorContent) -> (verbStart: Int32, verbCount: Int32, pointStart: Int32) {
        let verbStart = Int32(content.verbs.count), pointStart = Int32(content.points.count)
        let x0 = Float(rect.minX), y0 = Float(rect.minY), x1 = Float(rect.maxX), y1 = Float(rect.maxY)
        content.verbs += [VectorVerb.move.rawValue, VectorVerb.line.rawValue, VectorVerb.line.rawValue, VectorVerb.line.rawValue, VectorVerb.close.rawValue]
        content.points += [x0, y0, x1, y0, x1, y1, x0, y1]
        return (verbStart, 5, pointStart)
    }

    func testAClipInUserSpaceKeepsItsOwnTransform() {
        var content = VectorContent(), clip = VectorClip()
        content.nodes = [VectorNode()]
        content.transforms = [2, 0, 0, 3, 4, 5]
        content.clips = [clip]
        XCTAssertEqual(content.clipTransform(0, of: 0), .identity)
        clip.transform = 0
        content.clips.append(clip)
        XCTAssertEqual(content.clipTransform(1, of: 0), CGAffineTransform(a: 2, b: 0, c: 0, d: 3, tx: 4, ty: 5))
    }

    func testAClipInUnitsOfTheShapeIsStretchedOverIt() throws {
        func placed(_ box: CGRect?) -> CGRect? {
            var content = VectorContent(), clip = VectorClip(), node = VectorNode()
            if let box {
                let path = appendRect(box, into: &content)
                node.verbStart = path.verbStart
                node.verbCount = path.verbCount
                node.pointStart = path.pointStart
            }
            content.nodes = [node]
            content.transforms = [1, 0, 0, 1, 0.5, 0]
            clip.userSpace = false
            clip.transform = 0
            content.clips = [clip]
            return content.clipTransform(0, of: 0).map { CGRect(x: 0, y: 0, width: 1, height: 1).applying($0) }
        }
        XCTAssertEqual(placed(CGRect(x: 10, y: 20, width: 40, height: 8)), CGRect(x: 30, y: 20, width: 40, height: 8))
        XCTAssertNil(placed(CGRect(x: 10, y: 20, width: 40, height: 0)))
        XCTAssertNil(placed(CGRect(x: 10, y: 20, width: 0, height: 8)))
        XCTAssertNil(placed(nil))
    }

    func testTheBoundsOfAGroupAreItsTransformedParts() {
        var content = VectorContent(), clip = VectorClip()
        func node(_ end: Int32, group: Bool = false, transform: Int32 = -1, rect: CGRect? = nil) -> VectorNode {
            var n = VectorNode()
            n.end = end
            n.group = group
            n.transform = transform
            if let rect {
                let path = appendRect(rect, into: &content)
                n.verbStart = path.verbStart
                n.verbCount = path.verbCount
                n.pointStart = path.pointStart
            }
            return n
        }
        content.transforms = [1, 0, 0, 1, 5, 0, 2, 0, 0, 2, 0, 0, 1, 0, 0, 1, 0, 4]
        content.nodes = [
            node(5, group: true, transform: 1),
            node(2, transform: 0, rect: CGRect(x: 0, y: 0, width: 10, height: 10)),
            node(4, group: true, transform: 1),
            node(4, transform: 2, rect: CGRect(x: 1, y: 1, width: 3, height: 2)),
            node(5),
            node(6, rect: CGRect(x: 100, y: 100, width: 1, height: 1)),
            node(7, group: true)
        ]
        clip.userSpace = false
        content.clips = [clip]
        func bounds(_ index: Int) -> CGRect? {
            content.clipTransform(0, of: index).map { CGRect(x: 0, y: 0, width: 1, height: 1).applying($0) }
        }
        XCTAssertEqual(bounds(3), CGRect(x: 1, y: 1, width: 3, height: 2))
        XCTAssertEqual(bounds(2), CGRect(x: 1, y: 5, width: 3, height: 2))
        XCTAssertEqual(bounds(0), CGRect(x: 2, y: 0, width: 13, height: 14))
        XCTAssertNil(bounds(4))
        XCTAssertNil(bounds(6), "an empty group shows nothing")
    }
}

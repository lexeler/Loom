import Foundation
import LoomCompiler
import LoomCore
import LoomGeometry
import XCTest

final class VectorGeometryTests: XCTestCase {
    func testUniformScaleAndStrokeReach() throws {
        XCTAssertEqual(try XCTUnwrap(LoomVectorGeometry.uniformScale(a: 2, b: 0, c: 0, d: 2)), 2, accuracy: 1e-12)
        XCTAssertEqual(try XCTUnwrap(LoomVectorGeometry.uniformScale(CGAffineTransform(rotationAngle: 0.5).concatenating(CGAffineTransform(scaleX: -3, y: 3)))), 3, accuracy: 1e-9)
        XCTAssertNotNil(LoomVectorGeometry.uniformScale(a: 1, b: 0, c: 0, d: 1.00005))
        XCTAssertNil(LoomVectorGeometry.uniformScale(a: 1, b: 0, c: 0, d: 1.001))
        XCTAssertNil(LoomVectorGeometry.uniformScale(a: 1, b: 0, c: 0.6, d: 0.8))
        XCTAssertNil(LoomVectorGeometry.uniformScale(a: 0, b: 0, c: 0, d: 0))

        XCTAssertEqual(LoomVectorGeometry.strokeReach(width: 6, miterLimit: 5, mitered: true), 15, accuracy: 1e-12)
        XCTAssertEqual(LoomVectorGeometry.strokeReach(width: 6, miterLimit: 5, mitered: false), 3 * 2.0.squareRoot(), accuracy: 1e-12)
        XCTAssertEqual(LoomVectorGeometry.strokeReach(width: 4, miterLimit: 1, mitered: true), 2 * 2.0.squareRoot(), accuracy: 1e-12)
    }

    func testNodeIsStroked() {
        var node = VectorNode()
        XCTAssertFalse(node.isStroked)
        node.stroke = .color(0xff00_00ff)
        XCTAssertTrue(node.isStroked)
        node.strokeWidth = 0
        XCTAssertFalse(node.isStroked)
    }

    func testRotatedChildInsideObjectBoundingBoxGroupUsesExactTransformedBounds() throws {
        let svg = """
        <svg viewBox='0 0 100 100'>
            <defs><clipPath id='box' clipPathUnits='objectBoundingBox'><rect width='1' height='1'/></clipPath></defs>
            <g clip-path='url(#box)'>
                <path d='M0 0 L10 10 L10 0 Z' transform='rotate(45)' fill='red'/>
            </g>
        </svg>
        """
        let content = try LoomSVG.compile(svg).vector.content
        let groupIndex = try XCTUnwrap(content.nodes.firstIndex { $0.group && $0.clip >= 0 })
        let placed = try XCTUnwrap(content.clipTransform(content.nodes[groupIndex].clip, of: groupIndex))
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1).applying(placed)
        let diag = CGFloat(10 * 2.0.squareRoot())
        XCTAssertEqual(unit.minX, 0, accuracy: 1e-4)
        XCTAssertEqual(unit.minY, 0, accuracy: 1e-4)
        XCTAssertEqual(unit.maxX, diag / 2, accuracy: 1e-4)
        XCTAssertEqual(unit.maxY, diag, accuracy: 1e-4)
    }

    func testPathBoundsAndGradientTransform() throws {
        let svg = """
        <svg viewBox='0 0 100 100'>
            <defs>
                <linearGradient id='u' gradientUnits='userSpaceOnUse' gradientTransform='translate(4 6)'><stop stop-color='red'/><stop offset='1' stop-color='blue'/></linearGradient>
                <linearGradient id='o' gradientTransform='translate(0.5 0)'><stop stop-color='red'/><stop offset='1' stop-color='blue'/></linearGradient>
            </defs>
            <path d='M0 0 H1 V1 Z' fill='url(#u)'/>
            <path d='M10 20 Q50 -20 90 20' fill='url(#o)'/>
        </svg>
        """
        let content = try LoomSVG.compile(svg).vector.content
        let quadNode = try XCTUnwrap(content.nodes.last { !$0.group && $0.verbCount > 0 })
        let bounds = content.pathBounds(quadNode)
        XCTAssertEqual(bounds.minX, 10, accuracy: 1e-5)
        XCTAssertEqual(bounds.minY, 0, accuracy: 1e-5)
        XCTAssertEqual(bounds.maxX, 90, accuracy: 1e-5)
        XCTAssertEqual(bounds.maxY, 20, accuracy: 1e-5)

        let userGradient = try XCTUnwrap(content.gradients.first { $0.userSpace })
        let objectGradient = try XCTUnwrap(content.gradients.first { !$0.userSpace })
        let userSpace = try XCTUnwrap(content.gradientTransform(userGradient) { XCTFail("userSpace does not query box"); return nil })
        XCTAssertEqual(userSpace, CGAffineTransform(translationX: 4, y: 6))

        let objectSpace = try XCTUnwrap(content.gradientTransform(objectGradient) { bounds })
        XCTAssertEqual(CGRect(x: 0, y: 0, width: 1, height: 1).applying(objectSpace), CGRect(x: 50, y: 0, width: 80, height: 20))
        XCTAssertNil(content.gradientTransform(objectGradient) { CGRect(x: 0, y: 0, width: 10, height: 0) })
        XCTAssertNil(content.gradientTransform(objectGradient) { .null })
    }
}

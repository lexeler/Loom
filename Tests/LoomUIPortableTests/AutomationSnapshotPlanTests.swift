import XCTest
import LoomGeometry
@testable import LoomUI

final class AutomationSnapshotPlanTests: XCTestCase {
    func testSnapshotOrdersOnlyChangedGroupsAndRestoresThemAfterDrawing() {
        final class Layer: AutomationSnapshotLayer {
            let zPosition: CGFloat
            var sublayers: [Layer]?
            init(_ z: CGFloat, _ children: [Layer]? = nil) {
                zPosition = z
                sublayers = children
            }
        }
        let children = [Layer(5), Layer(0), Layer(5), Layer(0), Layer(-1)]
        let group = Layer(1, children)
        let back = Layer(0)
        let root = Layer(0, [group, back])
        var transactions = 0
        func still(_ body: () -> Void) {
            transactions += 1
            body()
        }
        AutomationSnapshotPlan.withOrderedLayers(root, withoutActions: still) {
            XCTAssertTrue(root.sublayers?.elementsEqual([back, group], by: ===) == true)
            XCTAssertTrue(group.sublayers?.elementsEqual([4, 1, 3, 0, 2].map { children[$0] }, by: ===) == true)
        }
        XCTAssertEqual(transactions, 3)
        XCTAssertTrue(root.sublayers?.elementsEqual([group, back], by: ===) == true)
        XCTAssertTrue(group.sublayers?.elementsEqual(children, by: ===) == true)
        for depths: [CGFloat] in [[], [1], [0, 0, 0], [-1, 0, 0, 20]] {
            let ordered = Layer(0, depths.map { Layer($0) })
            AutomationSnapshotPlan.withOrderedLayers(ordered, withoutActions: { _ in XCTFail() }) {
                XCTAssertEqual(ordered.sublayers?.map(\.zPosition), depths)
            }
        }
    }

    func testViewPixelsKeepTheScaleUntilASideOrTheAreaIsTooLarge() throws {
        let plain = try XCTUnwrap(AutomationSnapshotPlan.viewPixels(size: CGSize(width: 100.4, height: 50), scale: 2))
        XCTAssertEqual([plain.width, plain.height], [200, 100])
        XCTAssertEqual(plain.scale, 2)
        let wide = try XCTUnwrap(AutomationSnapshotPlan.viewPixels(size: CGSize(width: 16384, height: 100), scale: 2))
        XCTAssertEqual([wide.width, wide.height], [8192, 50])
        XCTAssertEqual(wide.scale, 0.5)
        let large = try XCTUnwrap(AutomationSnapshotPlan.viewPixels(size: CGSize(width: 8192, height: 8192), scale: 1))
        XCTAssertEqual([large.width, large.height], [4096, 4096])
        XCTAssertEqual(large.scale, 0.5)
    }

    func testViewPixelsMatchTheFormulaTheyReplace() {
        func old(_ size: CGSize, _ scale: CGFloat) -> [CGFloat]? {
            guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0, scale.isFinite, scale > 0 else { return nil }
            let scale = min(scale, 8192 / size.width, 8192 / size.height, (16_777_216 / (size.width * size.height)).squareRoot())
            let width = (size.width * scale).rounded(.down), height = (size.height * scale).rounded(.down)
            guard (1...8192).contains(width), (1...8192).contains(height), width * height <= 16_777_216 else { return nil }
            return [width, height, scale]
        }
        let sides: [CGFloat] = [-1, 0, 0.3, 1, 333.3, 4096, 5000.7, 8192, 20_000, 1e9, .infinity, .nan]
        for width in sides {
            for height in sides {
                for scale in [CGFloat(-1), 0, 0.01, 1, 1.5, 2, 3, .infinity, .nan] {
                    let made = AutomationSnapshotPlan.viewPixels(size: CGSize(width: width, height: height), scale: scale)
                    XCTAssertEqual(made.map { [CGFloat($0.width), CGFloat($0.height), $0.scale] }, old(CGSize(width: width, height: height), scale), "\(width)×\(height) @\(scale)")
                }
            }
        }
    }
}

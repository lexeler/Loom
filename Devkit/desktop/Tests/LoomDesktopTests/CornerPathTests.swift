@testable import LoomDesktop
import LoomCompiler
import LoomCore
import XCTest

final class CornerPathTests: XCTestCase {
    private typealias Corners = (tl: Double, tr: Double, br: Double, bl: Double)

    private let size = CGSize(width: 120, height: 80)
    private let cases: [(modifier: String, corners: Corners)] = [
        ("cornerRadius(topLeading: 80, curve: \"path\")", (80, 0, 0, 0)),
        ("cornerRadius(topLeading: 60, bottomTrailing: 60, curve: \"path\")", (60, 0, 60, 0)),
        ("cornerRadius(topLeading: 100, topTrailing: 50, curve: \"path\")", (80, 40, 0, 0)),
    ]

    private func picture(_ body: String) throws -> TestPNG.Picture {
        let source = "ZStack { \(body) }.frame(width: 120, height: 80).background(\"#000000\")"
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertTrue(try Desktop.run(screen, Options(["corner.loom", "--scale", "1", "--shot", file.path])))
        return try XCTUnwrap(TestPNG.decode(Data(contentsOf: file)))
    }

    private func depth(_ x: Double, _ y: Double, _ corners: Corners) -> Double {
        let left = x, right = 120 - x, top = y, bottom = 80 - y
        var depth = min(left, right, top, bottom)
        for (radius, dx, dy) in [(corners.tl, left, top), (corners.tr, right, top), (corners.br, right, bottom), (corners.bl, left, bottom)] where dx < radius && dy < radius {
            depth = min(depth, radius - hypot(radius - dx, radius - dy))
        }
        return depth
    }

    private func check(_ body: String, _ corners: Corners, ring: Double? = nil, _ note: String) throws {
        let picture = try picture(body)
        XCTAssertEqual([picture.width, picture.height], [120, 80])
        var wrong = 0
        for y in 0..<80 {
            for x in 0..<120 {
                let depth = depth(Double(x) + 0.5, Double(y) + 0.5, corners)
                guard abs(depth) > 1.5, ring.map({ abs(depth - $0) > 1.5 }) ?? true else { continue }
                let isInk = depth > 0 && ring.map { depth < $0 } ?? true
                if (picture.rgb(x, y).r > 128) != isInk { wrong += 1 }
            }
        }
        XCTAssertEqual(wrong, 0, note)
    }

    func testEveryKindOfDrawingFollowsTheLargeCorner() throws {
        let box = ".frame(width: 120, height: 80)", white = "[\"#ffffff\", \"#ffffff\"]"
        for (modifier, corners) in cases {
            let kinds = [
                "Rect().fill(\"#ffffff\")\(box).\(modifier)",
                "Rect().gradient(colors: \(white), angle: 90)\(box).\(modifier)",
                "Rect().gradient(type: \"radial\", colors: \(white))\(box).\(modifier)",
                "Rect().gradient(type: \"conic\", colors: \(white))\(box).\(modifier)",
                "ZStack { Rect().fill(\"#ffffff\")\(box) }\(box).\(modifier).clip()",
                "ZStack { ZStack { Rect().fill(\"#ffffff\")\(box).\(modifier) }\(box).clip() }\(box)",
                "Rect().fill(\"#ffffff\")\(box).\(modifier).opacity(0.9)",
                "Rect().fill(\"#ffffff\")\(box).\(modifier).blend(\"plusLighter\")",
            ]
            for kind in kinds { try check(kind, corners, kind) }
        }
    }

    func testABorderFollowsTheLargeCorner() throws {
        for (modifier, corners) in cases.prefix(2) {
            let body = "Rect().fill(\"#000000\").frame(width: 120, height: 80).\(modifier).border(\"#ffffff\", 6)"
            try check(body, corners, ring: 6, body)
        }
    }

    func testATurnedViewKeepsTheLargeCorner() throws {
        let body = "Rect().fill(\"#ffffff\").frame(width: 120, height: 80).cornerRadius(topLeading: 80, curve: \"path\").rotation(180)"
        try check(body, (0, 0, 80, 0), body)
    }

    func testAShadowFollowsTheLargeCorner() throws {
        let body = "Rect().fill(\"#000000\").frame(width: 120, height: 80).cornerRadius(topLeading: 80, curve: \"path\").shadow(color: \"#ffffff\", radius: 2, opacity: 1)"
        let shadow = try picture(body)
        XCTAssertLessThan(shadow.rgb(12, 12).r, 20)
        XCTAssertGreaterThan(shadow.rgb(22, 22).r, 40)
    }

    func testRadiiMatchTheSharedRule() throws {
        let geometry = LoomCornerGeometry(topLeading: 100, topTrailing: 50, bottomLeading: 0, bottomTrailing: 0)
        let inset = CGSize(width: 116, height: 76), expected = geometry.fitted(to: inset, inset: 2, proportional: true)
        let radii = Radii(path: geometry, size).map { max(0, $0 - 2) }.clamped(inset)
        XCTAssertTrue(radii.isPath)
        XCTAssertEqual(radii.tl, Double(expected.topLeading), accuracy: 1e-9)
        XCTAssertEqual(radii.tr, Double(expected.topTrailing), accuracy: 1e-9)
    }

    func testCornersUpToHalfTheShorterSideStayAsTheyWere() {
        for radius in stride(from: 0.0, through: 200, by: 0.7) {
            let even = LoomCornerGeometry(topLeading: radius, topTrailing: radius, bottomLeading: radius, bottomTrailing: radius)
            let path = Radii(path: even, size), plain = Radii(radius).clamped(size)
            XCTAssertFalse(path.isPath)
            XCTAssertEqual([path.tl, path.tr, path.br, path.bl], [plain.tl, plain.tr, plain.br, plain.bl])
        }
        let small = LoomCornerGeometry(topLeading: 40, topTrailing: 12, bottomLeading: 3, bottomTrailing: 39)
        XCTAssertFalse(Radii(path: small, size).isPath)
    }

    func testAPointIsHeldByALargeCorner() {
        let rect = CGRect(origin: .zero, size: size)
        let radii = Radii(path: LoomCornerGeometry(topLeading: 80, topTrailing: 0, bottomLeading: 0, bottomTrailing: 0), size)
        XCTAssertFalse(radii.contains(CGPoint(x: 2, y: 50), in: rect))
        XCTAssertTrue(radii.contains(CGPoint(x: 2, y: 79), in: rect))
        XCTAssertTrue(radii.contains(CGPoint(x: 60, y: 40), in: rect))
    }
}

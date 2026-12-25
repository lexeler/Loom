import Foundation
import LoomCore
import XCTest

final class GlassOutlineGeometryTests: XCTestCase {
    private struct SplitMix64 {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9e3779b97f4a7c15
            var z = state
            z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
            z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
            return z ^ (z >> 31)
        }

        mutating func nextInt(_ bound: Int) -> Int { Int(next() % UInt64(bound)) }

        mutating func nextDouble(_ low: Double, _ high: Double) -> Double {
            let unit = Double(next() >> 11) * (1.0 / 9007199254740992.0)
            return low + (high - low) * unit
        }
    }

    private static func refFlatten(_ raw: [(VectorVerb, [(x: Double, y: Double)])], pieces: Int) -> [[(x: Double, y: Double)]] {
        var rings: [[(x: Double, y: Double)]] = [], ring: [(x: Double, y: Double)] = []
        var last = (x: 0.0, y: 0.0), start = last
        func finish() {
            if ring.count > 1 { rings.append(ring) }
            ring = []
        }
        for (verb, p) in raw {
            switch verb {
            case .move:
                finish()
                start = p[0]
                ring = [p[0]]
                last = p[0]
            case .line:
                if ring.isEmpty { ring = [last] }
                ring.append(p[0])
                last = p[0]
            case .quad, .cubic:
                if ring.isEmpty { ring = [last] }
                let from = last
                for i in 1...pieces {
                    let t = Double(i) / Double(pieces), u = 1 - t
                    if verb == .quad {
                        ring.append((u * u * from.x + 2 * u * t * p[0].x + t * t * p[1].x,
                                     u * u * from.y + 2 * u * t * p[0].y + t * t * p[1].y))
                    } else {
                        ring.append((u * u * u * from.x + 3 * u * u * t * p[0].x + 3 * u * t * t * p[1].x + t * t * t * p[2].x,
                                     u * u * u * from.y + 3 * u * u * t * p[0].y + 3 * u * t * t * p[1].y + t * t * t * p[2].y))
                    }
                }
                last = p[p.count - 1]
            case .close:
                finish()
                last = start
            }
        }
        finish()
        return rings
    }

    private static func refBounds(_ raw: [(VectorVerb, [(x: Double, y: Double)])]) -> CGRect? {
        let points = refFlatten(raw, pieces: 256).flatMap { $0 }
        guard let first = points.first else { return nil }
        var low = first, high = first
        for p in points {
            low = (min(low.x, p.x), min(low.y, p.y))
            high = (max(high.x, p.x), max(high.y, p.y))
        }
        return CGRect(x: low.x, y: low.y, width: high.x - low.x, height: high.y - low.y)
    }

    private static func refRaw(_ steps: [MetalGlassPathSDF.Step]) -> [(VectorVerb, [(x: Double, y: Double)])] {
        func p(_ v: [Double]) -> (x: Double, y: Double) { (v[0], v[1]) }
        return steps.map { step in
            switch step {
            case let .move(a): (.move, [p(a)])
            case let .line(a): (.line, [p(a)])
            case let .quad(a, b): (.quad, [p(a), p(b)])
            case let .cubic(a, b, c): (.cubic, [p(a), p(b), p(c)])
            case .close: (.close, [])
            }
        }
    }

    private static func refCoverage(_ rings: [[(x: Double, y: Double)]], rect: CGRect, scale: Double, width: Int, height: Int) -> [UInt8]? {
        guard width > 0, height > 0, width <= 4096, height <= 4096 else { return nil }
        let samples = 4
        var out = [UInt8](repeating: 0, count: width * height)
        var row = [Double](repeating: 0, count: width)
        for j in 0..<height {
            for i in row.indices { row[i] = 0 }
            for s in 0..<samples {
                let y = Double(rect.maxY) - (Double(j) + (Double(s) + 0.5) / Double(samples)) / scale
                var crossings: [(x: Double, turn: Int)] = []
                for ring in rings {
                    for i in ring.indices {
                        let a = ring[i], b = ring[(i + 1) % ring.count]
                        guard (a.y <= y) != (b.y <= y) else { continue }
                        crossings.append(((a.x + (y - a.y) / (b.y - a.y) * (b.x - a.x) - Double(rect.minX)) * scale, b.y > a.y ? 1 : -1))
                    }
                }
                crossings.sort { $0.x < $1.x }
                var winding = 0
                for k in crossings.indices.dropLast() {
                    winding += crossings[k].turn
                    guard winding != 0 else { continue }
                    let from = max(0, crossings[k].x), to = min(Double(width), crossings[k + 1].x)
                    guard to > from else { continue }
                    for i in Int(from)..<min(width, Int(to.rounded(.up))) {
                        row[i] += max(0, min(Double(i + 1), to) - max(Double(i), from))
                    }
                }
            }
            for i in 0..<width { out[j * width + i] = UInt8(max(0, min(255, (row[i] * 255 / Double(samples)).rounded()))) }
        }
        return out
    }

    private static func refFit(_ content: VectorContent, _ node: VectorNode, into rect: CGRect,
                               frame: (content: VectorContent, node: VectorNode)? = nil) -> (steps: [MetalGlassPathSDF.Step], box: CGRect)? {
        var raw: [(VectorVerb, [(x: Double, y: Double)])] = []
        content.steps(node) { verb, points in raw.append((verb, points.map { ($0.x, $0.y) })) }
        guard let source = refBounds(raw), source.width > 0, source.height > 0, rect.width > 0, rect.height > 0 else { return nil }
        let k = min(Double(rect.width / source.width), Double(rect.height / source.height))
        let dx = Double(rect.minX) + (Double(rect.width) - Double(source.width) * k) / 2 - Double(source.minX) * k
        let dy = Double(rect.minY) + (Double(rect.height) - Double(source.height) * k) / 2 - Double(source.minY) * k
        let visible: CGRect
        if let frame {
            raw.removeAll(keepingCapacity: true)
            frame.content.steps(frame.node) { verb, points in raw.append((verb, points.map { ($0.x, $0.y) })) }
            guard let bounds = refBounds(raw) else { return nil }
            visible = bounds
        } else {
            visible = source
        }
        let steps: [MetalGlassPathSDF.Step] = raw.compactMap { verb, points in
            let p = points.map { [$0.x * k + dx, $0.y * k + dy] }
            switch verb {
            case .move: return .move(p[0])
            case .line: return .line(p[0])
            case .quad: return .quad(p[0], p[1])
            case .cubic: return .cubic(p[0], p[1], p[2])
            case .close: return .close
            }
        }
        let box = CGRect(x: Double(visible.minX) * k + dx, y: Double(visible.minY) * k + dy, width: Double(visible.width) * k, height: Double(visible.height) * k)
        return (steps, box)
    }

    private func makeVector(_ rng: inout SplitMix64, count: Int) -> (VectorContent, VectorNode) {
        var content = VectorContent()
        var node = VectorNode()
        for _ in 0..<count {
            let roll = rng.nextInt(10)
            let verb: VectorVerb
            if roll < 2 { verb = .move }
            else if roll < 5 { verb = .line }
            else if roll < 7 { verb = .quad }
            else if roll < 9 { verb = .cubic }
            else { verb = .close }
            content.verbs.append(verb.rawValue)
            for _ in 0..<verb.pointCount {
                content.points.append(Float(rng.nextDouble(-20, 80)))
                content.points.append(Float(rng.nextDouble(-20, 80)))
            }
        }
        node.verbStart = 0
        node.verbCount = Int32(content.verbs.count)
        node.pointStart = 0
        content.nodes.append(node)
        return (content, node)
    }

    func testCoverageFillsSquare() throws {
        let square: [[(x: Double, y: Double)]] = [[(1, 1), (3, 1), (3, 3), (1, 3)]]
        let coverage = try XCTUnwrap(GlassOutlineGeometry.coverage(square, rect: CGRect(x: 0, y: 0, width: 4, height: 4), scale: 1, width: 4, height: 4))
        XCTAssertEqual(coverage, [0, 0, 0, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 0, 0, 0])
    }

    func testEdgeCasesAndNonFiniteParity() {
        let invalidDims = [(0, 4), (4, 0), (-1, 4), (4097, 4), (4, 4097)]
        let square: [[(x: Double, y: Double)]] = [[(1, 1), (3, 1), (3, 3), (1, 3)]]
        let baseRect = CGRect(x: 0, y: 0, width: 4, height: 4)
        for (w, h) in invalidDims {
            XCTAssertNil(GlassOutlineGeometry.coverage(square, rect: baseRect, scale: 1, width: w, height: h))
        }
        XCTAssertEqual(GlassOutlineGeometry.coverage([], rect: baseRect, scale: 1, width: 4, height: 4), [UInt8](repeating: 0, count: 16))
        XCTAssertEqual(GlassOutlineGeometry.coverage([[(1, 1)]], rect: baseRect, scale: 1, width: 4, height: 4), [UInt8](repeating: 0, count: 16))
        XCTAssertEqual(GlassOutlineGeometry.coverage([[(0, 2), (4, 2)]], rect: baseRect, scale: 1, width: 4, height: 4), [UInt8](repeating: 0, count: 16))

        let specialCases: [([[(x: Double, y: Double)]], CGRect, Double)] = [
            ([[(Double.nan, 0), (3, 0), (3, 3), (0, 3)]], baseRect, 1),
            ([[(0, Double.nan), (3, 0), (3, 3), (0, 3)]], baseRect, 1),
            ([[(0, -Double.infinity), (3, 0), (3, Double.infinity), (0, 3)]], baseRect, 1),
            ([[(1e120, 0), (1e120 + 2, 0), (1e120 + 2, 4), (1e120, 4)]], CGRect(x: 1e120, y: 0, width: 4, height: 4), 1),
            (square, baseRect, 0),
            (square, baseRect, -1),
            (square, baseRect, .nan),
            (square, baseRect, .infinity),
            (square, CGRect(x: CGFloat.nan, y: 0, width: 4, height: 4), 1),
            (square, CGRect(x: 0, y: CGFloat.infinity, width: 4, height: 4), 1),
        ]
        for (rings, rect, scale) in specialCases {
            XCTAssertEqual(GlassOutlineGeometry.coverage(rings, rect: rect, scale: scale, width: 8, height: 8),
                           Self.refCoverage(rings, rect: rect, scale: scale, width: 8, height: 8))
        }

        let standalone: [MetalGlassPathSDF.Step] = [.move([10, 10]), .close, .move([20, 20])]
        var c = VectorContent()
        c.verbs = [VectorVerb.move.rawValue, VectorVerb.close.rawValue, VectorVerb.move.rawValue]
        c.points = [10, 10, 20, 20]
        var n = VectorNode()
        n.verbCount = 3
        XCTAssertNil(GlassOutlineGeometry.bounds(c, n))
        XCTAssertEqual(GlassOutlineGeometry.outline(steps: standalone, box: .zero, rect: baseRect, origin: .zero, scale: 1).coverage?(4, 4),
                       [UInt8](repeating: 0, count: 16))
        XCTAssertNil(GlassOutlineGeometry.bounds(VectorContent(), VectorNode()))
    }

    func testRandomizedParityAgainstReference() throws {
        var rng = SplitMix64(state: 0x1234_5678_9abc_def0)
        for seed in 0..<250 {
            let count = 1 + rng.nextInt(18)
            let (content, node) = makeVector(&rng, count: count)
            var raw: [(VectorVerb, [(x: Double, y: Double)])] = []
            content.steps(node) { verb, points in raw.append((verb, points.map { ($0.x, $0.y) })) }
            XCTAssertEqual(GlassOutlineGeometry.bounds(content, node), Self.refBounds(raw), "bounds \(seed)")

            let rect = CGRect(x: rng.nextDouble(-10, 20), y: rng.nextDouble(-10, 20),
                              width: rng.nextDouble(1, 64), height: rng.nextDouble(1, 64))
            let actualFit = GlassOutlineGeometry.fit(content, node, into: rect)
            let expectedFit = Self.refFit(content, node, into: rect)
            XCTAssertEqual(actualFit?.steps, expectedFit?.steps, "fit steps \(seed)")
            XCTAssertEqual(actualFit?.box, expectedFit?.box, "fit box \(seed)")

            if let fitted = actualFit {
                let origin = CGPoint(x: rng.nextDouble(-12, 12), y: rng.nextDouble(-12, 12))
                let scale = [0.5, 1.0, 1.5, 2.0][rng.nextInt(4)]
                let w = 1 + rng.nextInt(24), h = 1 + rng.nextInt(24)
                let viewRect = CGRect(x: rect.minX - rng.nextDouble(-5, 5), y: rect.minY - rng.nextDouble(-5, 5),
                                      width: Double(w) / scale, height: Double(h) / scale)
                let actualOutline = GlassOutlineGeometry.outline(steps: fitted.steps, box: fitted.box, rect: viewRect, origin: origin, scale: scale)
                let expectedRings = Self.refFlatten(Self.refRaw(fitted.steps), pieces: 24)
                XCTAssertEqual(actualOutline.coverage?(w, h), Self.refCoverage(expectedRings, rect: viewRect, scale: scale, width: w, height: h), "coverage \(seed)")
                XCTAssertEqual(GlassOutlineGeometry.coverage(expectedRings, rect: viewRect, scale: scale, width: w, height: h),
                               Self.refCoverage(expectedRings, rect: viewRect, scale: scale, width: w, height: h), "ring coverage \(seed)")
            }
        }
    }
}

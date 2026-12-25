import LoomCompiler
@testable import LoomCore
import XCTest

final class PlacedSpriteLayerTests: XCTestCase {
    private func pair(_ fragmentSource: String) throws -> (LoomShaderMachine, LoomShaderMachine) {
        let fragment = try LoomShaderMachine(LoomShaderLanguage.compile(fragmentSource, name: "dot"))
        let placer = try LoomShaderMachine(LoomShaderLanguage.compile("""
        LOOM_PLACE(spot) {
            float4 at = u.args[0];
            float4 step = u.args[2];
            float i = instance.index;
            return float4x4(float4(at.xy + step.xy * i, at.z, at.w + step.z * i),
                            u.args[1], float4(0), float4(step.w, 0, 0, 0));
        }
        """, name: "spot"))
        return (fragment, placer)
    }

    private let paint = "LOOM_INSTANCE(dot) { return half4(instance.args); }"

    private func bits(_ value: SIMD4<Float>) -> SIMD4<UInt32> {
        SIMD4(value.x.bitPattern, value.y.bitPattern, value.z.bitPattern, value.w.bitPattern)
    }

    private func coverageArguments(center: SIMD2<Float>, side: Float, turn: Float = 0,
                                   opacity: Float = 1, step: SIMD2<Float> = .zero) -> [SIMD4<Float>] {
        [SIMD4(center.x, center.y, side, turn), SIMD4(1, 0, 0, 1), SIMD4(step.x, step.y, 0, opacity)]
            + Array(repeating: .zero, count: 5)
    }

    func testCoverageSelectsSparseAndDenseAcrossOrderedBatches() throws {
        let (_, placer) = try pair(paint)
        let size = SIMD2<Float>(128, 128)
        var coverage = try XCTUnwrap(LoomPlacedSpriteCoverage(width: 128, height: 128, size: size))
        let small = coverageArguments(center: SIMD2(64, 64), side: 16)
        XCTAssertTrue(coverage.add(placer: placer, count: 4, time: 0, arguments: small))
        XCTAssertTrue(coverage.add(placer: placer, count: 4, time: 0, arguments: small))
        XCTAssertFalse(coverage.add(placer: placer, count: 1, time: 0, arguments: small))
        var dense = try XCTUnwrap(LoomPlacedSpriteCoverage(width: 128, height: 128, size: size))
        XCTAssertFalse(dense.add(placer: placer, count: 1, time: 0,
                                 arguments: coverageArguments(center: SIMD2(64, 64), side: 64)))
        var rotated = try XCTUnwrap(LoomPlacedSpriteCoverage(width: 128, height: 128, size: size))
        XCTAssertFalse(rotated.add(placer: placer, count: 1, time: 0,
                                   arguments: coverageArguments(center: SIMD2(64, 64), side: 40, turn: .pi / 4)))
    }

    func testCoverageClipsAndBoundsPreflightAndRestoresPlacerState() throws {
        let (_, placer) = try pair(paint)
        let size = SIMD2<Float>(128, 64)
        var coverage = try XCTUnwrap(LoomPlacedSpriteCoverage(width: 128, height: 64, size: size))
        let outside = coverageArguments(center: SIMD2(-300, -300), side: 16)
        let clipped = coverageArguments(center: SIMD2(-24, 32), side: 64)
        let hidden = coverageArguments(center: SIMD2(64, 32), side: 120, opacity: 0)
        placer.set(.instanceIndex, SIMD4(33, 0, 0, 0))
        placer.setArgument(0, SIMD4(7, 9, 3, 0.1))
        var samples = 0
        placer.sampler = { _, _, _ in
            samples += 1
            return SIMD4(1, 2, 3, 4)
        }
        let saved = placer.lanes
        XCTAssertTrue(coverage.add(placer: placer, count: 1, time: 3, arguments: outside))
        XCTAssertTrue(coverage.add(placer: placer, count: 1, time: 4, arguments: hidden))
        XCTAssertTrue(coverage.add(placer: placer, count: 2, time: 5, arguments: clipped))
        XCTAssertFalse(coverage.add(placer: placer, count: 1, time: 6, arguments: clipped))
        XCTAssertEqual(placer.lanes.r.map(bits), saved.r.map(bits))
        XCTAssertEqual(placer.lanes.started, saved.started)
        XCTAssertEqual(placer.lanes.active, saved.active)
        XCTAssertEqual(placer.lanes.skipped, saved.skipped)
        XCTAssertEqual(placer.lanes.left, saved.left)
        XCTAssertEqual(samples, 0)
        XCTAssertEqual(placer.sampler(.input0, .zero, nil), SIMD4(1, 2, 3, 4))
        XCTAssertEqual(samples, 1)

        var bounded = try XCTUnwrap(LoomPlacedSpriteCoverage(width: 128, height: 64, size: size))
        XCTAssertTrue(bounded.add(placer: placer, count: 512, time: 0, arguments: outside))
        XCTAssertFalse(bounded.add(placer: placer, count: 1, time: 0, arguments: outside))
        var unknown = try XCTUnwrap(LoomPlacedSpriteCoverage(width: 128, height: 64, size: size))
        XCTAssertFalse(unknown.add(placer: placer, count: 1, time: 0, arguments: []))
        XCTAssertFalse(unknown.add(placer: placer, count: Int.max, time: 0, arguments: outside))
        XCTAssertNil(LoomPlacedSpriteCoverage(width: 16_385, height: 1, size: size))
        XCTAssertNil(LoomPlacedSpriteCoverage(width: 1, height: 1, size: SIMD2(.infinity, 1)))
    }

    func testSparseTilesMatchDenseFloatBitsForOverlappingRotatedClippedSprites() throws {
        let width = 67, height = 35, size = SIMD2<Float>(67, 35)
        let layer = try XCTUnwrap(LoomPlacedSpriteLayer(width: width, height: height))
        var dense = [SIMD4<Float>](repeating: .zero, count: width * height)
        let uv = "LOOM_INSTANCE(dot) { return half4(instance.args.rgb + float3(instance.uv.x, instance.uv.y, instance.index * 0.125), instance.args.w); }"
        let cases: [(String, [SIMD4<Float>], Int)] = [
            (paint, [SIMD4(33, 17, 100, 0), SIMD4(0.125, -0.25, 0.5, 0.25), SIMD4(0, 0, 0, 1)], 1),
            (uv, [SIMD4(31, 31, 26, 0.7), SIMD4(0.75, 0.25, 2, 0.6), SIMD4(4, -7, 0.15, 1)], 4),
            (paint, [SIMD4(66.2, 34, 17, 0.3), SIMD4(3, 0.75, -0.5, 1.5), SIMD4(-2, -1, 0.2, 2)], 3),
            (uv, [SIMD4(-2, 4, 17, -0.4), SIMD4(0.25, 0.125, 0.75, -0.5), SIMD4(5, 1, 0.2, 1)], 2),
        ]
        for (shader, args, count) in cases {
            let (f, p) = try pair(shader), (g, q) = try pair(shader)
            LoomPlacedSprites.draw(fragment: f, placer: p, count: count, size: size, width: width,
                                   height: height, time: 0.25, arguments: args, into: &dense)
            LoomPlacedSprites.draw(fragment: g, placer: q, count: count, size: size, width: width,
                                   height: height, time: 0.25, arguments: args, into: layer)
        }
        var sparse = [SIMD4<Float>](repeating: .zero, count: dense.count)
        var seen = Set<Int>()
        layer.forEachPixel { at, value in
            XCTAssertTrue(sparse.indices.contains(at))
            XCTAssertTrue(seen.insert(at).inserted)
            sparse[at] = value
        }
        XCTAssertEqual(layer.allocatedPixels, width * height)
        XCTAssertEqual(seen.count, dense.count)
        XCTAssertEqual(sparse.map(bits), dense.map(bits))
    }

    func testSparseTileKeepsSourceOverEncounterOrderPastTheTileEdges() throws {
        let layer = try XCTUnwrap(LoomPlacedSpriteLayer(width: 65, height: 33))
        let size = SIMD2<Float>(65, 33)
        let (f, p) = try pair(paint)
        let positions = SIMD4<Float>(32.5, 31.5, 7, 0)
        let red = SIMD4<Float>(0.5, 0, 0, 0.5), blue = SIMD4<Float>(0, 0, 0.5, 0.5)
        for color in [red, blue] {
            LoomPlacedSprites.draw(fragment: f, placer: p, count: 1, size: size, width: 65, height: 33,
                                   time: 0, arguments: [positions, color, SIMD4(0, 0, 0, 1)], into: layer)
        }
        var found: [Int: SIMD4<Float>] = [:]
        layer.forEachPixel { at, value in found[at] = value }
        XCTAssertEqual(found[31 * 65 + 31], blue + red * (1 - blue.w))
        XCTAssertEqual(found[32 * 65 + 32], blue + red * (1 - blue.w))
        XCTAssertNil(found[0])
        XCTAssertLessThan(layer.allocatedPixels, 65 * 33)
    }

    func testLayerRejectsInvalidOrOversizedDimensionsAndAcceptsTheExactLimit() throws {
        for invalid in [Int.min, -1, 0, 16_385, Int(Int32.max), Int.max] {
            XCTAssertNil(LoomPlacedSpriteLayer(width: invalid, height: 1))
            XCTAssertNil(LoomPlacedSpriteLayer(width: 1, height: invalid))
        }
        let edge = 16_384
        let layer = try XCTUnwrap(LoomPlacedSpriteLayer(width: edge, height: edge))
        XCTAssertEqual(layer.allocatedPixels, 0)
        let (f, p) = try pair(paint)
        let size = SIMD2<Float>(Float(edge), Float(edge))
        let point = Float(edge) - 0.5
        LoomPlacedSprites.draw(fragment: f, placer: p, count: 1, size: size, width: edge, height: edge,
                               time: 0, arguments: [SIMD4(point, point, 1, 0), SIMD4(1, 0, 0, 1), SIMD4(0, 0, 0, 1)], into: layer)
        var found: [Int: SIMD4<Float>] = [:]
        layer.forEachPixel { at, v in found[at] = v }
        XCTAssertEqual(layer.allocatedPixels, 32 * 32)
        XCTAssertEqual(found, [edge * edge - 1: SIMD4(1, 0, 0, 1)])
    }

    func testZeroAndClippedSpritesAllocateNothingAndAnExtremeEdgeStaysSparse() throws {
        let width = 16_383, height = 16_384, size = SIMD2(Float(width), Float(height))
        let layer = try XCTUnwrap(LoomPlacedSpriteLayer(width: width, height: height))
        let (zero, place) = try pair("LOOM_INSTANCE(dot) { return half4(-0.0, 0, -0.0, 0); }")
        let (color, other) = try pair(paint)
        LoomPlacedSprites.draw(fragment: color, placer: other, count: 1, size: size, width: width, height: height,
                               time: 0, arguments: [SIMD4(-100, -100, 1, 0), SIMD4(1, 0, 0, 1), SIMD4(0, 0, 0, 1)], into: layer)
        LoomPlacedSprites.draw(fragment: zero, placer: place, count: 1, size: size, width: width, height: height,
                               time: 0, arguments: [SIMD4(100, 100, 4, 0), .zero, SIMD4(0, 0, 0, 1)], into: layer)
        XCTAssertEqual(layer.allocatedPixels, 0)
        layer.forEachPixel { _, _ in XCTFail("zero or clipped contribution") }

        var denseZero = [SIMD4<Float>](repeating: .zero, count: 16)
        let (zeroDense, zeroPlace) = try pair("LOOM_INSTANCE(dot) { return half4(-0.0, 0, -0.0, 0); }")
        LoomPlacedSprites.draw(fragment: zeroDense, placer: zeroPlace, count: 1, size: SIMD2(4, 4), width: 4, height: 4,
                               time: 0, arguments: [SIMD4(2, 2, 8, 0), .zero, SIMD4(0, 0, 0, 1)], into: &denseZero)
        XCTAssertEqual(denseZero.map(bits), Array(repeating: SIMD4<UInt32>.zero, count: denseZero.count))

        LoomPlacedSprites.draw(fragment: color, placer: other, count: 1, size: size, width: width, height: height,
                               time: 0, arguments: [SIMD4(Float(width) - 0.5, Float(height) - 0.5, 1, 0), SIMD4(1, 0, 0, 1), SIMD4(0, 0, 0, 1)], into: layer)
        var found: [Int: SIMD4<Float>] = [:]
        layer.forEachPixel { at, v in found[at] = v }
        XCTAssertEqual(layer.allocatedPixels, 31 * 32)
        XCTAssertEqual(found, [width * height - 1: SIMD4(1, 0, 0, 1)])
    }
}

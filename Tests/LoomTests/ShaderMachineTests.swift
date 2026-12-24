import LoomCompiler
@testable import LoomCore
import XCTest

final class ShaderMachineTests: XCTestCase {
    func machine(_ source: String) throws -> LoomShaderMachine {
        try LoomShaderMachine(try LoomShaderLanguage.compile(source, name: "s"))
    }

    func testControlFlowCallsAndArrays() throws {
        let m = try machine("""
        constant float weights[4] = {1, 2, 3, 4};
        static float twice(float x) { return x * 2; }
        static float pick(int i) { const float local[3] = {10, 20, 30}; return local[i]; }
        LOOM_FILL(s) {
            float sum = 0;
            for (int i = 0; i < 10; i++) {
                if (i == 1) { continue; }
                if (i == 4) { break; }
                sum += weights[i];
            }
            float3 v = float3(1, 2, 3);
            v.zx = v.xz;
            float2x2 m = float2x2(float2(1, 2), float2(3, 4));
            float2 w = m * float2(1, 1);
            return half4(sum, twice(twice(v.x)) + pick(7), w.x + w.y, position.x + u.args[1].y);
        }
        """)
        m.set(.position, SIMD4(5, 6, 0, 0))
        m.setArgument(1, SIMD4(0, 0.5, 0, 0))
        XCTAssertEqual(m.run(), SIMD4(8, 42, 10, 5.5))
    }

    func testOpenLoopsStopAtTheirBoundOrTheLimit() throws {
        let cases: [(String, [(Float, Float)])] = [
            ("for (int i = 0; i < n; i++) { a += 1; }", [(0, 0), (-3, 0), (5, 5), (1024, 1024), (5000, 1024)]),
            ("for (int i = -n; i <= n; i++) { if (i == 0) { continue; } a += 1; }", [(0, 0), (4, 8), (-1, 0)]),
            ("for (int i = n; i > 0; i -= 3) { a += float(i); }", [(10, 22), (0, 0)]),
            ("for (int i = 0; i < 20 && a < float(n); i += 2) { a += float(i); }", [(5, 6), (1000, 90)]),
            ("for (uint i = 7u; i < uint(n); i++) { if (i == 9u) { break; } a += float(i); }", [(8, 7), (100, 15), (3, 0)]),
            ("for (int i = 0; i < min(n, 6); i++) { for (int k = i; k < min(n, 90); k++) { a += 1; } }", [(3, 6), (6, 21)]),
            ("int r = n > 4 ? -1 : 4; for (int y = -r; y <= r; y++) { for (int x = -r; x <= r; x++) { a += 1; } }", [(3, 81), (9, 0)]),
            ("for (int i = 0; i < 9; i++) { for (int k = 0; k < i + 1; k++) { a += 1; } }", [(0, 45)]),
            ("int i = 4; for (int i = 0; i < 5 - i; i++) { a += 1; }", [(0, 3)]),
        ]
        for (loop, values) in cases {
            let m = try machine("LOOM_FILL(s) { float a = 0; int n = int(u.args[0].x); \(loop) return half4(a); }")
            for (n, expected) in values {
                m.setArgument(0, SIMD4(n, 0, 0, 0))
                XCTAssertEqual(m.run().x, expected, "\(loop) \(n)")
            }
        }
    }

    func testVectorsAreComparedByComponent() throws {
        let cases: [(String, SIMD4<Float>)] = [
            ("float4(any(p < 0.0) ? 1 : 0, all(p < 9.0) ? 1 : 0, any(p.xy > p.yx) ? 1 : 0, all(p == p) ? 1 : 0)", SIMD4(1, 1, 1, 1)),
            ("float4(any(p > 9.0) ? 1 : 0, all(p >= 0.0) ? 1 : 0, all(p.xy != p.xy) ? 1 : 0, any(!(p < 9.0)) ? 1 : 0)", SIMD4(0, 0, 0, 0)),
            ("select(p, -p, p < 0.0)", SIMD4(3, 2, 7, 0.5)),
            ("select(p, 1.0, p > 2.5 || p < -1.0)", SIMD4(1, 2, 1, 0.5)),
            ("select(p, float4(8), p.x > p.y && true)", SIMD4(8, 8, 8, 8)),
            ("float4(uint4(17, 18, 19, 20) % 5u)", SIMD4(2, 3, 4, 0)),
            ("float4(7 - int4(1, 2, 3, 4) * 2)", SIMD4(5, 3, 1, -1)),
            ("float4(int4(3) << 2)", SIMD4(12, 12, 12, 12)),
            ("float4(int4(-7, 7, -8, 5) % 5)", SIMD4(-2, 2, -3, 0)),
            ("float4(-17 % int4(5, -5, 3, 17))", SIMD4(-2, -2, -2, 0)),
            ("select(float4(1), float4(2), p / 0.0 * 0.0 == p / 0.0 * 0.0)", SIMD4(1, 1, 1, 1)),
            ("select(float4(1), float4(2), p / 0.0 * 0.0 != p)", SIMD4(2, 2, 2, 2)),
            ("float4(any(p / 0.0 * 0.0 < 1.0) ? 1 : 0, all(!(p / 0.0 * 0.0 >= 1.0)) ? 1 : 0, 0, 0)", SIMD4(0, 1, 0, 0)),
            ("float4(any(int2(position) % 2 == 1) ? 1 : 0, all(int2(position) % 2 == 1) ? 1 : 0, any(true) ? 1 : 0, all(false) ? 1 : 0)", SIMD4(1, 0, 1, 0)),
        ]
        for (value, expected) in cases {
            let m = try machine("LOOM_FILL(s) { float4 p = float4(3, 2, -7, 0.5); return half4(\(value)); }")
            m.set(.position, SIMD4(5, 6, 0, 0))
            XCTAssertEqual(m.run(), expected, value)
        }
    }

    func testIntegersWrapLikeTheGPU() throws {
        let m = try machine("""
        LOOM_FILL(s) {
            uint h = 4000000000u * 3u;
            int d = 7 / (int(position.x) - 5);
            int r = -7 % 3;
            uint shifted = 1u << 33;
            return half4(float(h % 1000u), float(d), float(r), float(shifted));
        }
        """)
        m.set(.position, SIMD4(5, 0, 0, 0))
        let out = m.run()
        XCTAssertEqual(out[0], Float((UInt32(4_000_000_000) &* 3) % 1000))
        XCTAssertEqual(out[1], 7)
        XCTAssertEqual(out[2], -1)
        XCTAssertEqual(out[3], 2)
    }

    private func chain(_ branches: [Int]) -> LoomShaderProgram {
        let functions = branches.enumerated().map { i, count in
            let one = LoomShaderExpr.construct(.float4, [.float(1)])
            let inner: [LoomShaderStmt] = [.result(i == 0 ? one : .call(i - 1, []))]
            let body = (0 ..< count).reduce(inner) { body, _ in [.branch(.bool(true), body, []), .result(one)] }
            return LoomShaderFunction(parameters: 0, locals: [], returns: .float4, body: body)
        }
        return LoomShaderProgram(kind: .fill, globals: [], globalValues: [], functions: functions)
    }

    func testAChainOfCallsInsideBranchesIsRefused() throws {
        let long = chain(Array(repeating: 40, count: 128))
        XCTAssertNoThrow(try long.validate())
        XCTAssertThrowsError(try LoomShaderMachine(long))
    }

    func testTheDeepestProgramRunsInTheStackOfAWorker() throws {
        var branches = [40]
        while (try? LoomShaderMachine(chain(branches + [0]))) != nil { branches.append(0) }
        XCTAssertGreaterThan(branches.count, 80)
        let machine = try LoomShaderMachine(chain(branches)), done = expectation(description: "drawn")
        let thread = Thread {
            XCTAssertEqual(machine.run(), SIMD4(1, 1, 1, 1))
            done.fulfill()
        }
        thread.stackSize = 1 << 20
        thread.start()
        wait(for: [done], timeout: 10)
    }

    func testBuiltInCorpusRunsOnTheCPU() throws {
        for (name, source) in try ShaderLanguageTests.builtInCorpus() {
            guard let program = try? LoomShaderLanguage.compile(source, name: name) else { continue }
            let m = try LoomShaderMachine(program)
            m.sampler = { _, uv, _ in SIMD4(uv.x, uv.y, 0, 1) }
            m.set(.size, SIMD4(64, 32, 0, 0))
            m.set(.scale, SIMD4(2, 0, 0, 0))
            m.set(.time, SIMD4(0.5, 0, 0, 0))
            for i in 0 ..< 8 { m.setArgument(i, SIMD4(0.3, 0.6, 0.9, 1)) }
            for y in stride(from: 0, to: 32, by: 7) {
                for x in stride(from: 0, to: 64, by: 9) {
                    m.set(.position, SIMD4(Float(x), Float(y), 0, 0))
                    m.set(.color, SIMD4(0.2, 0.4, 0.6, 1))
                    let v = m.run()
                    XCTAssertFalse(v.x.isNaN || v.w.isNaN, "\(name) \(x),\(y)")
                }
            }
        }
    }
}

import Foundation
import LoomCompiler
@testable import LoomCore
import XCTest

final class MetalShaderFileTests: XCTestCase {
    private func read(_ source: String, _ others: [String: String] = [:]) throws -> LoomMetalShaderFile {
        try LoomMetalShaderFile(source, file: "a/main.metal") { others[$0] }
    }

    private func pixel(_ source: String, _ name: String) throws -> SIMD4<Float> {
        let machine = try LoomShaderMachine(try LoomShaderLanguage.compile(source, name: name))
        machine.set(.position, SIMD4(5, 6, 0, 0))
        machine.setArgument(0, SIMD4(0.25, 0.5, 0.75, 1))
        return machine.run()
    }

    private func problem(_ source: String, _ others: [String: String] = [:]) throws -> String {
        let shader = try XCTUnwrap(read(source, others).shaders.last)
        guard case let .failure(problem) = shader.result else { return "converted" }
        return problem.description
    }

    func testEveryBuiltInShaderIsFoundWithOnlyItsHelpers() throws {
        let path = ShaderLanguageTests.packageRoot.appendingPathComponent("Sources/LoomUI/Shaders/LoomShaders.metal")
        let source = try String(contentsOf: path, encoding: .utf8)
        let entries = source.components(separatedBy: "\n").filter { $0.hasPrefix("LOOM_") }
        let file = try LoomMetalShaderFile(source, file: "LoomShaders.metal")
        let shaders = file.shaders.filter(\.isLoomFunction)
        XCTAssertEqual(shaders.count, entries.count)
        let fixtures = ShaderLanguageTests.packageRoot.appendingPathComponent("Tests/Fixtures/shader-language")
        for shader in shaders {
            let fixture = fixtures.appendingPathComponent("\(shader.name).wgsl")
            guard FileManager.default.fileExists(atPath: fixture.path) else {
                XCTAssertThrowsError(try shader.result.get(), shader.name)
                continue
            }
            let program = try shader.result.get()
            XCTAssertEqual(program.functions.count, shader.source.components(separatedBy: "\n").filter { $0.hasPrefix("static ") || $0.hasPrefix("LOOM_") }.count, shader.name)
            for helper in shader.helpers { XCTAssertGreaterThan(shader.source.components(separatedBy: helper).count, 2, "\(shader.name) \(helper)") }
        }
        for shader in file.shaders where !shader.isLoomFunction {
            guard case let .failure(problem) = shader.result else { return XCTFail(shader.name) }
            XCTAssertTrue(problem.message.hasPrefix("a plain "), "\(shader.name) \(problem)")
        }
    }

    func testHelpersConstantsMacrosAndIncludesGiveTheHandWrittenPixels() throws {
        let file = try read("""
        #pragma once
        #include <metal_stdlib>
        #include "../Loom/LoomShaderHeader.metal"
        #include "shared/noise.metal"
        using namespace metal;
        #define GAIN 0.5 // half of it
        #define LONG_SUM (GAIN + \\
                          0.25)

        // This header belongs to nobody.

        struct Unused { float4 position [[position]]; };
        constant float weights[2] = { 1.0, 3.0 };
        float later(float x);
        static float unused(float x) { return x; }

        // Doubles.
        __attribute__((unused)) static float twice(float x) { return later(x) * 2; } /* } */
        LOOM_FILL(first) {
            return half4(twice(position.x) * GAIN, metal::sin(noise(position.y)), weights[1] * LONG_SUM, u.args[0].x);
        }
        static float later(float x) { return x + 1; }
        LOOM_COLOR_EFFECT(second) { return color; }
        """, ["a/shared/noise.metal": "#ifndef NOISE\n#define NOISE\n#include \"deep.metal\"\nstatic float noise(float x) { return deep(x) * 3; }\n#endif\n",
              "a/shared/deep.metal": "static float deep(float x) { return x - 1; }"])
        XCTAssertEqual(file.shaders.map(\.name), ["first", "second"])
        let first = file.shaders[0], second = file.shaders[1]
        XCTAssertEqual(Set(first.helpers), ["deep", "noise", "weights", "later", "twice"])
        XCTAssertTrue(first.source.contains("// Doubles."))
        XCTAssertFalse(first.source.contains("nobody"))
        XCTAssertEqual(second.helpers, [])
        XCTAssertNoThrow(try second.result.get())
        let byHand = """
        LOOM_FILL(first) { return half4((position.x + 1) * 2 * 0.5, sin((position.y - 1) * 3), 3.0 * (0.5 + 0.25), u.args[0].x); }
        """
        XCTAssertNoThrow(try first.result.get())
        XCTAssertEqual(try pixel(first.source, "first"), try pixel(byHand, "first"))
    }

    func testMacroValuesAreReplacedAsTheyStand() throws {
        let source = [
            "#define SUM 1.0 + 2.0", "#define NEGATIVE -1.0", "#define HALF /* of it */ 0.5", "#define TWO 2.0 /* twice */ // or so", "#define LONG 1.0 + \\", "    3.0",
            "LOOM_FILL(f) { return half4(SUM * 2.0, 1.0 -NEGATIVE, HALF + TWO, LONG * 2.0); }"
        ]
        let byHand = try pixel("LOOM_FILL(f) { return half4(1.0 + 2.0 * 2.0, 1.0 - -1.0, 0.5 + 2.0, 1.0 + 3.0 * 2.0); }", "f")
        XCTAssertEqual(byHand, SIMD4(5, 2, 2.5, 7))
        for end in ["\n", "\r\n"] {
            let shader = try XCTUnwrap(read(source.joined(separator: end)).shaders.first)
            XCTAssertNoThrow(try shader.result.get())
            XCTAssertEqual(try pixel(shader.source, "f"), byHand)
        }
    }

    func testNoShaderDisappearsWithoutAReason() throws {
        let fills = "LOOM_FILL(f) { return half4(1); }\nLOOM_FILL(g) { return half4(1); }"
        let cases = [
            ("namespace n { static float h(float x) { return x; } }\n", "a/main.metal:1: namespace with a block"),
            ("\nnamespace {\nconstant float k = 1;\n}\n", "a/main.metal:2: namespace with a block"),
            ("extern \"C\" {\nfloat h(float x);\n}\n", "a/main.metal:1: extern with a block"),
            ("struct S { float x; }\n", "a/main.metal:1: LOOM_FILL has to start a declaration of its own"),
            ("#define K 1 /* one\n or two */\n", "a/main.metal:1: a comment that starts in a # line has to end there")
        ]
        for (start, expected) in cases {
            XCTAssertThrowsError(try read(start + fills), start) { XCTAssertTrue("\($0)".hasPrefix(expected), "\($0)") }
        }
        XCTAssertEqual(try read("using namespace metal;\nextern float h(float x);\n" + fills).shaders.map(\.name), ["f", "g"])
    }

    func testReasonsNameTheFileAndTheLine() throws {
        let fill = "LOOM_FILL(f) { return half4(help(position.x)); }"
        let cases: [(String, String)] = [
            ("static float help(float x) {\n    return x;\n}\n\nLOOM_FILL(f) {\n    while (true) {}\n    return half4(help(1));\n}", "a/main.metal:6: "),
            ("// one\n// two\nstatic float help(float x) {\n    discard_fragment();\n    return x;\n}\n\(fill)", "a/main.metal:4: "),
            ("#include \"b.metal\"\n\(fill)", "a/b.metal:3: "),
            ("#include \"none.metal\"\n\(fill)", "none.metal"),
            ("#define help(x) ((x) * 2)\n\(fill)", "a/main.metal:1: help is a macro with parameters; write it as a function"),
            ("#define K 1\n#define K 2\nstatic float help(float x) { return K; }\n\(fill)", "a/main.metal:2: K is defined twice, the first time at a/main.metal:1"),
            ("#define K 1\n#define K 2\n#define K 2\nstatic float help(float x) { return K; }\n\(fill)", "a/main.metal:2: K is defined twice, the first time at a/main.metal:1"),
            ("#define K 1\n#undef K\n#define K 1\nstatic float help(float x) { return K; }\n\(fill)", "a/main.metal:1: K loses its value again at a/main.metal:2"),
            ("#if FAST\n#define K 1\n#endif\nstatic float help(float x) { return K; }\n\(fill)", "a/main.metal:2: K is inside #if"),
            ("#ifdef FAST\nstatic float help(float x) { return x; }\n#endif\n\(fill)", "a/main.metal:2: help is inside #if"),
            ("#if FAST\n#include \"c.metal\"\n#endif\n\(fill)", "a/c.metal:1: help is inside #if"),
            ("kernel void f(uint2 id [[thread_position_in_grid]]) {}", "a/main.metal:1: a plain kernel function; a shader block holds a LOOM_ function, such as LOOM_FILL"),
            ("// \"\"\"\nLOOM_FILL(f) { return half4(1); }", "a/main.metal:2: three quotes"),
            ("LOOM_OTHER(f) { return half4(1); }", "a/main.metal:1: "),
        ]
        let others = ["a/b.metal": "static float help(float x) {\n    float y = x;\n    y = missing(y);\n    return y;\n}", "a/c.metal": "static float help(float x) { return x; }"]
        for (source, expected) in cases {
            let message = try problem(source, others)
            XCTAssertTrue(message.contains(expected), "\(message) should contain \(expected)")
        }
        XCTAssertThrowsError(try read("static float a() { return 1;")) { XCTAssertEqual("\($0)", "a/main.metal:1: a declaration has no end") }
        XCTAssertThrowsError(try read("\n/* open")) { XCTAssertEqual("\($0)", "a/main.metal:2: a comment has no end") }
        XCTAssertThrowsError(try read("\n}")) { XCTAssertEqual("\($0)", "a/main.metal:2: a bracket closes nothing") }
    }

    func testMacrosThatGrowStopAtALimit() throws {
        let names = (0..<24).map { "M\(Character(UnicodeScalar(97 + $0)!))" }
        let macros = zip(names, names.dropFirst()).map { "#define \($0) \($1) + \($1)\n" }.joined()
        let message = try problem(macros + "#define \(names[23]) 1\nLOOM_FILL(f) { return half4(Ma); }")
        XCTAssertEqual(message, "a/main.metal:25: f is longer than 256 KB once its macros are replaced")
    }

    func testDamagedFilesDoNotCrash() throws {
        let path = ShaderLanguageTests.packageRoot.appendingPathComponent("Sources/LoomUI/Shaders/LoomShaders.metal")
        let bytes = Array(try Data(contentsOf: path).prefix(9000)), marks = Array("{}()[];#/*\\\n\"L".utf8)
        var seed: UInt64 = 7
        func next(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int(seed >> 33) % n
        }
        var read = 0
        for _ in 0..<60 {
            var damaged = bytes
            for _ in 0..<1 + next(3) { damaged[next(damaged.count)] = marks[next(marks.count)] }
            if next(3) == 0 { damaged.removeSubrange(next(damaged.count)...) }
            if let file = try? LoomMetalShaderFile(String(decoding: damaged, as: UTF8.self), file: "x") { read += file.shaders.count }
        }
        XCTAssertGreaterThan(read, 0)
    }
}

@testable import LoomUI
import XCTest

final class MetalGlassFetchFreeTests: XCTestCase {
    private let head = "#include <metal_stdlib>\nstruct GCOut { float4 p [[position]]; };\n"
    private let mix = """
    fragment float4 gc_mix_frag(GCOut in [[stage_in]], float4 cur [[color(0)]], constant float* X [[buffer(2)]]) {
        if (X[0] > 0) { return cur * X[0]; }
        return cur;
    }
    """
    private let mixTexture = """

    fragment float4 gc_mix_frag_tex(GCOut in [[stage_in]], texture2d<float> fbIn [[texture(6)]]) {
        return fbIn.read(uint2(in.p.xy));
    }

    """
    private let group = "fragment half4 gc_group_frag(GCOut in [[stage_in]], half4 dst [[color(0)]]) { return dst; }"
    private let over = "\nfragment half4 gc_over_frag(GCOut in [[stage_in]]) { return 0; }\n"

    func testFragmentsThatReadTheFramebufferAreCutOutWhole() {
        XCTAssertEqual(MetalGlassFetchFree.program(head + mix + mixTexture + group + over), head + mixTexture + over)
    }

    func testOtherProgramsStayAsTheyAre() {
        for program in ["", head, head + mixTexture + over, "float4 gc_mix_frag(float4 cur) { return cur; }"] {
            XCTAssertEqual(MetalGlassFetchFree.program(program), program)
        }
        let open = head + "fragment float4 gc_mix_frag(GCOut in [[stage_in]]) { if (true) { return 0; }"
        XCTAssertEqual(MetalGlassFetchFree.program(open), open)
    }

    func testEveryFragmentWithATextureTwinIsReplaced() {
        let names = ["gc_vibrant_frag", "gc_displace_frag", "gc_displace_native_frag", "gc_mix_frag", "gc_lift_frag", "gc_most_frag", "gc_group_frag"]
        for name in names {
            for type in ["float4", "half4"] {
                XCTAssertEqual(MetalGlassFetchFree.program(head + "fragment \(type) \(name)(GCOut in [[stage_in]]) { return 0; }" + over), head + over, name)
            }
            XCTAssertEqual(MetalGlassFetchFree.replacement(for: name), name + "_tex")
            XCTAssertNil(MetalGlassFetchFree.replacement(for: name + "_tex"))
        }
        XCTAssertNil(MetalGlassFetchFree.replacement(for: "gc_over_frag"))
        XCTAssertNil(MetalGlassFetchFree.replacement(for: "rim_frag"))
    }
}

import Foundation
import LoomCompiler
import XCTest
@testable import LoomCore

final class ColorTextTests: XCTestCase {
    private var samples: [UInt32] {
        var values: [UInt32] = [0, .max, 0x1234_5678, 0x00ff_00ff, 0x0000_00ff, 0xabcd_ef01]
        for bit in 0 ..< 32 {
            values += [1 << UInt32(bit), (1 << UInt32(bit)) - 1]
        }
        var state: UInt32 = 2_463_534_242
        for step in 0 ..< 20_000 {
            state ^= state << 13
            state ^= state >> 17
            state ^= state << 5
            values.append(state >> UInt32(step % 32))
        }
        return values
    }

    func testPackedColorsKeepEightLowercaseDigits() {
        for value in samples {
            XCTAssertEqual(ColorRef.rgba(value).string, "#" + String(format: "%08x", value))
        }
    }

    func testPackedColorsReadBackFromTheirText() {
        for value in samples {
            XCTAssertEqual(ColorRef(string: ColorRef.rgba(value).string), .rgba(value))
        }
    }

    func testPackedColorsKeepCompoundSyntaxAndRejectNonHexDigits() {
        XCTAssertEqual(ColorRef(string: "#0aBcDeF1"), .rgba(0x0abc_def1))
        XCTAssertEqual(ColorRef(string: "#abc|#def"), .themed(.rgba(0xaabb_ccff), .rgba(0xddee_ffff)))
        XCTAssertEqual(ColorRef(string: "#abc@=0.5"), .fixed(.rgba(0xaabb_ccff), 0.5))
        XCTAssertNil(ColorRef(string: "#+1234567"))
        XCTAssertNil(ColorRef(string: "#12345g78"))
    }

    func testShortHexColorsFillTheirMissingDigits() {
        for value in samples {
            let six = String(format: "%06x", value & 0xff_ffff), three = String(format: "%03X", value & 0xfff)
            let doubled = UInt32(three.map { "\($0)\($0)" }.joined() + "ff", radix: 16)
            XCTAssertEqual(ColorRef(string: "#" + six), .rgba(value << 8 | 0xff))
            XCTAssertEqual(ColorRef(string: "#" + three), doubled.map(ColorRef.rgba))
        }
        for text in ["#", "#1", "#12", "#1234", "#12345", "#1234567", "#12g", "#12345g"] {
            XCTAssertNil(ColorRef(string: text), text)
        }
    }

    func testSignsWithoutTheirPartnersStayInTheName() {
        for name in ["a=b", "a#1", "card(1", "mix", "mixed)", "a~0.5", "a,b", "grün", "e\u{301}", "#\u{301}fff", String(repeating: "a", count: 64)] {
            XCTAssertEqual(ColorRef(string: name), .token(name))
        }
        for text in ["", "clear", "none", "|", "a|", "a|b|c", "a@", "a@=", "a*", "@1", "a+b", "a+b~", "mix(a,b)", "mix(a,b,1)c", String(repeating: "a", count: 65)] {
            XCTAssertNil(ColorRef(string: text), text)
        }
        XCTAssertEqual(ColorRef(string: "a=b@=0.5"), .fixed(.token("a=b"), 0.5))
        XCTAssertEqual(ColorRef(string: "a*0.5@0.25|#fff"), .themed(.alpha(.shade(.token("a"), 0.5), 0.25), .rgba(.max)))
        XCTAssertEqual(ColorRef(string: "mixhsb(mix(a,#000,0.5),b*2,0.25)@0.5"),
                       .alpha(.mixHSB(.mixColors(.token("a"), .rgba(0xff), 0.5), .shade(.token("b"), 2), 0.25), 0.5))
    }

    func testFractionsAreTheSameNumbersAsDouble() {
        var texts = ["0", "1", "1.0", "007", "0.1", ".5", "5.", "1e-1", "0x1p-2", "+0.5", "00000000000000000000.25", "0.123456789012345", "0.99999999999999999999",
                     ".", "0.5.5", "0.5x", " 0.5", "nan", ""]
        for value in samples.prefix(4000) { texts += ["0.\(value)", "0.\(value)\(value)"] }
        for text in texts {
            let fraction = Double(text).flatMap { $0.isFinite ? min(1, $0) : nil }
            XCTAssertEqual(ColorRef(string: "mix(a,b,\(text))"), fraction.map { .mixColors(.token("a"), .token("b"), $0) }, text)
        }
        XCTAssertEqual(ColorRef(string: "a@0.12"), .alpha(.token("a"), 0.12))
    }

    func testCompoundColorsKeepTheirText() {
        XCTAssertEqual(ColorRef.themed(.rgba(0xff), .rgba(0x0a0b_0c0d)).string, "#000000ff|#0a0b0c0d")
        XCTAssertEqual(ColorRef.alpha(.rgba(0x00ff_00ff), 0.5).string, "#00ff00ff@0.5")
        XCTAssertEqual(ColorRef.mixColors(.rgba(0), .rgba(.max), 0.25).string, "mix(#00000000,#ffffffff,0.25)")
    }

    func testClearTextAndBordersAreTransparentInsteadOfDefault() throws {
        let document = try LoomCompiler.compile("""
        state shown = false
        VStack {
            Text("Badge").color(shown ? .accent : .clear).border(shown ? .accent : .clear, 2)
            Text("Plain").color(shown ? .accent : nil)
        }.color(.red)
        """)
        let runtime = LoomRuntime(document: document)
        let badge = runtime.root.children[0], plain = runtime.root.children[1]
        XCTAssertEqual(badge.effectiveForeground, .rgba(0))
        XCTAssertEqual(badge.style.borderColor, .rgba(0))
        XCTAssertEqual(plain.effectiveForeground, .token("red"))
        runtime.set("shown", .bool(true))
        _ = runtime.flush()
        XCTAssertEqual(badge.effectiveForeground, .token("accent"))
        XCTAssertEqual(badge.style.borderColor, .token("accent"))
    }

    func testMixedRejectsWrappedMixOperandsThatCannotRoundTrip() {
        let mixed = ColorRef.mixColors(.token("accent"), .token("text"), 0.5)
        let alphaWrapped = ColorRef.withOpacity(mixed, 0.5)
        let fixedWrapped = ColorRef.fixed(mixed, 0.5)
        let shadeWrapped = ColorRef.shade(mixed, 0.8)
        for wrapped in [alphaWrapped, fixedWrapped, shadeWrapped] {
            XCTAssertNil(ColorRef.mixed(wrapped, .token("bg"), 0.5))
            XCTAssertNil(ColorRef.mixed(.token("bg"), wrapped, 0.5))
        }
    }
}

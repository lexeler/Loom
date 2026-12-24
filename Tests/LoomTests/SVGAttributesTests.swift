import XCTest
@testable import LoomCompiler

final class SVGAttributesTests: XCTestCase {
    private var seed: UInt64 = 0x9e37_79b9_7f4a_7c15

    private func next(_ bound: Int) -> Int {
        seed ^= seed << 13
        seed ^= seed >> 7
        seed ^= seed << 17
        return Int(truncatingIfNeeded: seed >> 33) % bound
    }

    private func text(_ parts: [String]) -> String { (0..<next(9)).map { _ in parts[next(parts.count)] }.joined() }

    func testEveryNameIsInTheTableOnce() {
        XCTAssertEqual(SVGName.known.count, SVGName.allCases.count)
        XCTAssertEqual(Set(SVGName.known.values).count, SVGName.allCases.count)
        XCTAssertLessThanOrEqual(SVGName.allCases.count, UInt64.bitWidth)
    }

    func testAttributesAreReadBySymbolAndByText() {
        var attributes = SVGAttributes(), expected: [String: String] = [:]
        let names = Array(SVGName.known.keys).sorted() + ["class", "data-name", "onclick", "é", "xmlns:a"]
        for step in 0..<20_000 {
            let name = names[next(names.count)], value = next(3) == 0 ? nil : String(step)
            attributes[name] = value
            expected[name] = value
            XCTAssertEqual(attributes.count, expected.count)
            let other = names[next(names.count)]
            XCTAssertEqual(attributes[other], expected[other])
            if let known = SVGName.known[other] { XCTAssertEqual(attributes[known], expected[other]) }
        }
    }

    func testTrimmingAgreesWithFoundation() {
        let parts = [" ", "\t", "\n", "\r", "\r\n", "\u{0B}", "\u{0C}", "\u{85}", "\u{A0}", "\u{2028}", "\u{3000}", "\u{200B}", "\u{7F}", "\0", "\u{301}", "é", "a", "%", "5"]
        for _ in 0..<20_000 {
            let text = text(parts)
            XCTAssertEqual(Array(text.trimmed().unicodeScalars), Array(text.trimmingCharacters(in: .whitespaces).unicodeScalars))
            XCTAssertEqual(Array(text.trimmed(newlines: true).unicodeScalars), Array(text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars))
        }
    }

    func testPlainNumbersAreTheOnesOfDouble() {
        let parts = ["0", "1", "5", "9", "00", "123456", "9007199254740993", ".", "-", "+", "e5", "x", " ", "%", "٣"]
        var read = 0
        for _ in 0..<50_000 {
            let text = text(parts)
            guard let number = text.plainNumber else { continue }
            read += 1
            XCTAssertEqual(number.bitPattern, Double(text)?.bitPattern, text)
        }
        XCTAssertGreaterThan(read, 1_000)
        for text in ["", "-", ".", "+.", "1.2.3", "1-", "0x10", "inf", "nan", "1e3"] { XCTAssertNil(text.plainNumber, text) }
    }
}

import LoomCore
import XCTest
@testable import LoomCompiler

final class RegexMessageTests: XCTestCase {
    private func warnings(_ source: String) throws -> [CompileError] {
        var found: [CompileError] = []
        _ = try LoomCompiler.compile("state text = \"a\"\nstate wide = true\n" + source, warnings: { found.append($0) })
        return found
    }

    func testPatternsThatNeverWorkAreReportedWithTheReason() throws {
        let cases = [
            (#"(?:ab)+"#, "groups without a capture (?:…) are not supported, write (…) (character 1)"),
            (#"a+?"#, "a lazy repetition is not supported (character 3)"),
            (#"a++"#, "a possessive repetition is not supported (character 3)"),
            (#"[\\s\\S]"#, #"\\S is not supported in a class, for any character write (.|\\n|\\r) (character 4)"#),
            (#"a\\/b"#, "/ needs no backslash (character 2)"),
            (#"(?i)abc"#, "flags such as (?i) are not supported (character 1)"),
            (#"(a)\\1"#, #"references such as \\1 are not supported (character 4)"#),
            (#"a(?=b)"#, "looking ahead is not supported (character 2)"),
            (#"\\p{Lu}"#, #"only \\p{L}, \\p{M} and \\p{N} are supported (character 1)"#),
            (#"[z-a]"#, "a range in a class goes from a lower to a higher character (character 4)"),
            (#"a{,3}"#, #"a count is written {2}, {2,} or {2,5}, and a { as text \\{ (character 2)"#),
            (#"(a"#, "a ( has no ) (character 1)"),
            (#"\\A[0-9]+"#, #"\\A is not supported, write ^ (character 1)"#),
            (#"a{100}{2}"#, "two repetitions in a row are not supported (character 7)"),
            (#"(a{90}){2}"#, "its counts make it longer than 128 bytes"),
        ]
        for (pattern, reason) in cases {
            for name in ["regexMatches", "regexExtract", "regexFindAll"] {
                let found = try warnings("Text(str(\(name)(text, \"\(pattern)\")))")
                XCTAssertEqual(found.map(\.description), ["3:10: \(name) can't read this pattern and always returns nil: \(reason)"], pattern)
                XCTAssertTrue(found.allSatisfy(\.strict), pattern)
            }
        }
    }

    func testEveryConstantPatternIsChecked() throws {
        let found = try warnings("""
        let lazy = "a+?"
        func check(part) = regexMatches(part, wide ? "(?:a)" : "a+")
        VStack {
            Text(regexExtract(text, lazy) ?? "")
            Text(check(text) == true ? "yes" : "no").onTap { text = regexExtract(text, "[\\\\\\\\D]") ?? "" }
        }
        """)
        XCTAssertEqual(found.map(\.line).sorted(), [4, 6, 7])
        XCTAssertEqual(Set(found.map(\.message)).count, 3)
    }

    func testPatternsThatWorkAndUnknownOnesAreNotReported() throws {
        for pattern in [
            #""^[0-9]+([.,][0-9]*)?$""#, #""(@[a-zA-Z0-9_]+|#[\\p{L}\\p{M}\\p{N}_]+)""#, #""[\\p{L}\\p{M}\\p{N}_]((.|\\n|\\r)*[\\p{L}\\p{M}\\p{N}_])?""#,
            #""^([A-Za-z][A-Za-z0-9+.-]*:|//)""#, #""\\{\\{[a-zA-Z0-9_]+\\}\\}""#, #""[a-d&&b-c]""#, #""\\bcat\\b""#, #""a{2,5}b{2,}""#, #""\\D\\S\\W\\P{L}[^\\-\\]]""#, "\"\"", "text", "\"a\" + text",
        ] {
            XCTAssertEqual(try warnings("Text(str(regexFindAll(text, \(pattern))))").map(\.message), [], pattern)
        }
    }

    func testTheReasonAppearsExactlyWhenTheEngineRefuses() {
        var seed: UInt64 = 7
        func below(_ limit: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(seed >> 33) % limit
        }
        let pieces = [
            "a", "é", "(", ")", "(?", ":", "[", "]", "[^", "{", "}", "{2}", "{1,3}", "{,", "?", "*", "+", "|", "^", "$", "\\", "\\d", "\\S", "\\p{L}", "\\P{N}", "\\b",
            "-", ",", ".", "0", "9", "\\]", "\\-", "128", "&&",
        ]
        var refused = 0
        for _ in 0..<30_000 {
            let pattern = (0..<below(12)).map { _ in pieces[below(pieces.count)] }.joined(), isRefused = LoomRegex.matches("", pattern: pattern) == nil
            XCTAssertEqual(LoomRegex.problem(in: pattern) != nil, isRefused, pattern)
            if isRefused { refused += 1 }
        }
        XCTAssertTrue((10_000...29_000).contains(refused), "\(refused)")
        for length in [128, 129] { XCTAssertEqual(LoomRegex.problem(in: String(repeating: "a", count: length)) == nil, length == 128) }
        for depth in [16, 17] {
            let nested = String(repeating: "(", count: depth) + "a" + String(repeating: ")", count: depth)
            XCTAssertEqual(LoomRegex.problem(in: nested), depth == 16 ? nil : "groups nest deeper than 16 (character 17)")
        }
    }
}

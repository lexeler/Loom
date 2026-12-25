import XCTest
@testable import LoomCore

final class MarkdownMarksTests: XCTestCase {
    private func shown(_ source: String) -> String {
        let rich = LoomRichMarkdown.parse(source)
        let units = Array(rich.string.utf16)
        return rich.runs.map { run in
            let text = String(decoding: units[run.location..<(run.location + run.length)], as: UTF16.self)
            let styles = [(run.weight == "bold", "b"), (run.italic, "i"), (run.strike, "s"), (run.spoiler, "h"), (run.code, "c")].filter(\.0).map(\.1).joined()
            let link = run.link.map { "->" + $0 } ?? ""
            return styles.isEmpty && link.isEmpty ? text : "{\(styles)\(link)|\(text)}"
        }.joined()
    }

    private func check(_ cases: [(String, String)], file: StaticString = #filePath, line: UInt = #line) {
        for (source, expected) in cases { XCTAssertEqual(shown(source), expected, source, file: file, line: line) }
    }

    func testMarksWithNothingInsideStayVisible() {
        check([
            ("Card ****1234", "Card ****1234"),
            ("Card **** 1234", "Card **** 1234"),
            ("Rating: *****", "Rating: *****"),
            ("****", "****"),
            ("a ~~~~ b", "a ~~~~ b"),
            ("not ~~~struck~~~ out", "not ~~~struck~~~ out"),
            ("a |||| b", "a |||| b"),
            ("~~~~ then ~~old~~", "~~~~ then {s|old}"),
            ("|||| then ||secret||", "|||| then {h|secret}")
        ])
    }

    func testStarsCloseTheNearestFittingMark() {
        check([
            ("*one **two *three* four** five*", "{i|one }{bi|two three four}{i| five}"),
            ("***both***", "{bi|both}"),
            ("***bold** italic*", "{bi|bold}{i| italic}"),
            ("***italic* bold**", "{bi|italic}{b| bold}"),
            ("****twice****", "{b|twice}"),
            ("*one**", "{i|one}*"),
            ("**one*", "*{i|one}"),
            ("*open **bold**", "*open {b|bold}"),
            ("2 * 3 * 5", "2 * 3 * 5"),
            ("**a** b **c", "{b|a} b **c")
        ])
    }

    func testBracketsKeepPythonArgumentsApart() {
        check([
            ("f(*args) and g(*rest)", "f(*args) and g(*rest)"),
            ("f(**kw) and g(**rest)", "f(**kw) and g(**rest)"),
            ("(*really*) and [**now**]", "({i|really}) and [{b|now}]"),
            ("**Sorry :(**", "{b|Sorry :(}"),
            ("**Sorry :(** *[* {*{*", "{b|Sorry :(} {i|[} {{i|{}"),
            ("**) or** *]*", "{b|) or} {i|]}")
        ])
    }

    func testBoldTextMayTouchLettersAndQuotes() {
        check([
            ("これは**「重要」**です", "これは{b|「重要」}です"),
            ("**Note:**text", "{b|Note:}text"),
            ("слово**«Важно»**слово", "слово{b|«Важно»}слово")
        ])
    }

    func testCodeEndsAtAsManyBackticksAsItStartsWith() {
        check([
            ("Use ``a`b`` here", "Use {c|a`b} here"),
            ("`` `x` ``", "{c|`x`}"),
            ("```\nlet a = 1\n```", "{c|let a = 1}"),
            ("` a `", "{c|a}"),
            ("`  `", "{c|  }"),
            ("`a``b` c", "{c|a``b} c"),
            ("``a` b", "``a` b"),
            (#"\``a`"#, "`{c|a}"),
            ("``**a** [b](c)``", "{c|**a** [b](c)}")
        ])
    }

    func testCodeInSeveralBackticksHidesBracketsFromLinks() {
        check([
            ("[``]`(`` x](u)", "{c->u|]`(}{->u| x}"),
            ("``[a](`b`)`` [c](d)", "{c|[a](`b`)} {->d|c}")
        ])
    }

    func testALinkLeavesItsTitleOut() {
        for (source, target) in [
            (#"[a](https://example.com "Title")"#, "https://example.com"),
            (#"[a](https://example.com 'It is "it"')"#, "https://example.com"),
            ("[a](https://example.com (Title))", "https://example.com"),
            (#"[a](https://example.com/b_(c) "Title (d)")"#, "https://example.com/b_(c)"),
            (#"[a](https://example.com "say \"hi\"")"#, "https://example.com"),
            ("[a](\n  https://example.com\n  \"Title\"\n)", "https://example.com"),
            ("[a](<https://example.com/b c>)", "https://example.com/b c"),
            (#"[a](<https://example.com/b)c> "Title")"#, "https://example.com/b)c"),
            ("[a](<>)", ""),
            ("[a]()", "")
        ] {
            for links in [LoomMarkdown.parse(source + "!").links, LoomRichMarkdown.parse(source + "!").links] {
                XCTAssertEqual(links.map(\.target), [target], source)
                XCTAssertEqual(links.map(\.range), [NSRange(location: 0, length: 1)], source)
            }
            XCTAssertEqual(LoomRichMarkdown.parse(source + "!").string, "a!", source)
        }
    }

    func testATargetThatOnlyLooksLikeATitleIsKept() {
        for (source, target) in [
            ("[a](two words)", "two words"),
            (#"[a](say "one" two)"#, #"say "one" two"#),
            (#"[a](b"c")"#, #"b"c""#),
            ("[a](<b)", "<b")
        ] {
            XCTAssertEqual(LoomMarkdown.parse(source).links.map(\.target), [target], source)
            XCTAssertEqual(LoomRichMarkdown.parse(source).links.map(\.target), [target], source)
        }
    }

    func testLongTextsOfOpenMarksAreReadToTheEnd() {
        for unit in ["*a ", "**a ", "***a** ", "*(", "`", "` ``", "[a](b \"", "[a](b '", "[a]((", "[a](()", "[a](<b "] {
            let source = String(repeating: unit, count: 20_000) + " **end**"
            let rich = LoomRichMarkdown.parse(source)
            XCTAssertTrue(rich.string.hasSuffix("end"), unit)
            XCTAssertEqual(rich.runs.last?.weight, "bold", unit)
        }
    }
}

import Foundation
@testable import LoomTools
import XCTest

final class CodeTypingTests: XCTestCase {
    private struct Page {
        var text: String
        var selection: NSRange

        init(_ marked: String) {
            let parts = marked.components(separatedBy: "|")
            text = parts.joined()
            let start = parts[0].utf16.count
            selection = NSRange(location: start, length: parts.count > 2 ? parts[1].utf16.count : 0)
        }

        mutating func apply(_ edit: CodeEdit) {
            if let new = edit.text {
                let range = edit.range ?? selection
                text = (text as NSString).replacingCharacters(in: range, with: new)
                selection = NSRange(location: range.location + new.utf16.count, length: 0)
            }
            if let next = edit.selection { selection = next }
        }

        var marked: String {
            let source = text as NSString
            let selected = selection.length > 0 ? source.substring(with: selection) + "|" : ""
            return source.substring(to: selection.location) + "|" + selected + source.substring(from: NSMaxRange(selection))
        }
    }

    private func check(_ original: String, _ keys: String, _ expected: String, syntax: CodeTyping.Syntax = .loom, line: UInt = #line) {
        var page = Page(original)
        for key in keys {
            let typing = CodeTyping(page.text, syntax: syntax)
            let caret = page.selection.location
            switch key {
            case "⌫":
                page.apply(CodeEdit(text: "", range: typing.emptyPair(around: caret) ?? NSRange(location: caret - 1, length: 1)))
            case "\n":
                page.apply(typing.newline(at: caret))
            default:
                page.apply(typing.insertion(of: key, at: caret))
            }
        }
        XCTAssertEqual(page.marked, expected, line: line)
    }

    func testPairsCloseOnlyInCodeAndBeforeFreeSpace() {
        check("Text|", "(\"", "Text(\"|\")")
        check("|", "[{", "[{|}]")
        check("|name", "(", "(|name")
        check("|, 2", "[", "[|], 2")
        check(#"Text("a | b")"#, "(", #"Text("a (| b")"#)
        check("// | x", "{", "// {| x")
        check("say |", "(", "say (|)", syntax: .plain)
    }

    func testTypingAClosingCharacterStepsOverItOnlyInCode() {
        check("Text(|)", ")", "Text()|")
        check(#"Text("Hi|")"#, "\"", #"Text("Hi"|)"#)
        check(#"Text("Nice :|)")"#, ")", #"Text("Nice :)|)")"#)
        check(#"Text("Say \\|")"#, "\"", #"Text("Say \\"|)"#)
        check(#"Text("Say \|")"#, "\"", #"Text("Say \"|")"#)
        check(#"Text("Total: \(round(|))")"#, ")", #"Text("Total: \(round()|)")"#)
        check("Text(\"\"\"hello|\"\"\")", "\"\"\"", "Text(\"\"\"hello\"\"\"|)")
        check(#"{"key":"|]"}"#, "]", #"{"key":"]|]"}"#, syntax: .json)
        check("{\"title\":\"draft\n,\"items\":[|]}", "]", "{\"title\":\"draft\n,\"items\":[]|}", syntax: .json)
    }

    func testAClosingBracketOnABlankLineLosesOneIndent() {
        check("VStack {\n        |", "}", "VStack {\n    }|")
        check("VStack {\n  |", "}", "VStack {\n}|")
        check("VStack { a |", "}", "VStack { a }|")
        check("Text(\"\"\"\r\n    |\n\"\"\")", "}", "Text(\"\"\"\r\n    }|\n\"\"\")")
    }

    func testDeleteTakesAnEmptyPairInCode() {
        check("Text(|)", "⌫", "Text|")
        check(#"Text("|")"#, "⌫", "Text(|)")
        check(#"Text("Sizes (|)")"#, "⌫", #"Text("Sizes |)")"#)
        check("/* x (|) */", "⌫", "/* x |) */")
        check("Text(\"|\"\"raw\"\"\")", "⌫", "Text(|\"\"raw\"\"\")")
        check("https://example.test (|)", "⌫", "https://example.test |", syntax: .plain)
        XCTAssertNil(CodeTyping("", syntax: .loom).emptyPair(around: 0))
        XCTAssertNil(CodeTyping("(]", syntax: .loom).emptyPair(around: 1))
    }

    func testReturnKeepsTheIndentAndTheLineEndingAndOpensBrackets() {
        check("  VStack {|}\r\nText()", "\n", "  VStack {\r\n      |\r\n  }\r\nText()")
        check("\tText()|", "\n", "\tText()\n\t|")
        check("VStack {|", "\n", "VStack {\n    |")
        check("Text(\"🌿\")\r\n  Text()|", "\n", "Text(\"🌿\")\r\n  Text()\r\n  |")
        check("Text()\r\nVStack {|}\n", "\n", "Text()\r\nVStack {\n    |\n}\n")
        check("  /* (|) */", "\n", "  /* (\n  |) */")
    }

    private func comment(_ original: String) -> String {
        var page = Page(original)
        page.apply(CodeTyping(page.text, syntax: .loom).commentToggle(page.selection))
        return page.marked
    }

    func testCommentsKeepIndentsBlankLinesAndEndings() {
        for ending in ["\n", "\r\n", "\r"] {
            let block = ["  Text(\"🐈\")", "  ", "    Divider()", ""].joined(separator: ending)
            let commented = ["  // Text(\"🐈\")", "  ", "  //   Divider()", ""].joined(separator: ending)
            XCTAssertEqual(comment("|" + block + "|next"), "|" + commented + "|next")
            XCTAssertEqual(comment("|" + commented + "|next"), "|" + block + "|next")
        }
        XCTAssertEqual(comment("a\n|// b\nc|"), "a\n|// // b\n// c|")
        XCTAssertEqual(comment("a\n//b|"), "a\n|b|")
    }

    private func imported(_ original: String) -> String {
        var page = Page(original)
        page.apply(CodeTyping(page.text, syntax: .loom).libraryImport("Kit", preserving: page.selection))
        return page.marked
    }

    func testAnImportGoesAfterTheLastImportOfTheHeader() {
        XCTAssertEqual(imported("|"), "import Kit\n|")
        XCTAssertEqual(imported("Text(|)"), "import Kit\nText(|)")
        XCTAssertEqual(imported("// top\nimport A\n\nimport B\nText(|)\nimport C"), "// top\nimport A\n\nimport B\nimport Kit\nText(|)\nimport C")
        XCTAssertEqual(imported("import A\r\nText(|)"), "import A\r\nimport Kit\r\nText(|)")
        XCTAssertEqual(imported("import A|"), "import A\nimport Kit\n|")
        XCTAssertEqual(imported("import Kit|"), "import Kit\n|")
        XCTAssertEqual(imported("imp|ort A\nText()"), "imp|ort A\nimport Kit\nText()")
        XCTAssertEqual(imported("import Kit // sizes\nText(|)"), "import Kit // sizes\nText(|)")
        XCTAssertEqual(imported("import A\r\nimport\tKit // sizes|"), "import A\r\nimport\tKit // sizes\r\n|")
        XCTAssertEqual(imported("/*\nimport Kit\n*/\nText(|)"), "import Kit\n/*\nimport Kit\n*/\nText(|)")
        XCTAssertEqual(imported("let example = \"\"\"\nimport Kit\n\"\"\"\nText(|)"), "import Kit\nlet example = \"\"\"\nimport Kit\n\"\"\"\nText(|)")
        XCTAssertEqual(imported("import A /* other\n library */\nText(|)"), "import Kit\nimport A /* other\n library */\nText(|)")
        XCTAssertEqual(imported("import A\n|import Kit\nText()|"), "import A\nimport Kit\n|import Kit\nText()|")
    }

    func testTheCaretGoesToTheFirstPlaceToFillIn() {
        for (snippet, expected) in [(#"Text("")"#, 6), ("Slider(value: 1)", 14), ("Divider()", 8), ("VStack {  }", 9), ("Text", nil), (#"Image(name: "")"#, 12)] as [(String, Int?)] {
            XCTAssertEqual(CodeTyping.caret(inInserted: snippet), expected, snippet)
        }
    }

    private func match(_ source: String, _ caret: Int, ignoring ignored: Set<Int> = []) -> [Int]? {
        CodeTyping(source, syntax: .loom).matchingBrackets(at: caret, ignoring: ignored.contains).map { [$0.0, $0.1] }
    }

    func testBracketsMatchBothWaysAndSkipIgnoredOnes() {
        let source = "VStack { HStack([1, 2]) }"
        for (caret, expected) in [(7, [7, 24]), (25, [7, 24]), (16, [15, 22]), (17, [16, 21]), (0, nil)] as [(Int, [Int]?)] {
            XCTAssertEqual(match(source, caret), expected, "\(caret)")
        }
        XCTAssertNil(match("(((", 0))
        XCTAssertEqual(match("())", 0, ignoring: [1]), [0, 2])
        XCTAssertEqual(match("())", 3, ignoring: [1]), [0, 2])
        XCTAssertNil(match("())", 1, ignoring: [0, 1]))
    }

    func testTheBracketSearchStopsAtTheSameDistanceBothWays() {
        for distance in 4095...4097 {
            let source = "{🌿" + String(repeating: " ", count: distance - 3) + "}"
            for caret in [0, distance + 1] {
                XCTAssertEqual(match(source, caret), distance <= 4096 ? [0, distance] : nil, "\(distance) \(caret)")
            }
        }
    }
}

import Foundation
import LoomCompiler
import LoomCore
@testable import LoomLanguageServer
import LoomTools
import XCTest

final class LanguageServerTests: XCTestCase {
    private final class Client {
        let server: LoomLanguageServer
        private var id = 0

        init(prelude: String? = nil) {
            var profile = LoomHostProfile.current
            if let prelude { profile = LoomHostProfile(name: "Test", prelude: { prelude }, preludeDocs: { nil }, docs: [:], libraries: { .standard }) }
            server = LoomLanguageServer(profile: profile)
            _ = ask("initialize", ["capabilities": [String: Any]()])
        }

        func ask(_ method: String, _ params: [String: Any] = [:]) -> [String: Any] {
            id += 1
            let answers = server.handle(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
            XCTAssertEqual(answers.count, 1)
            XCTAssertEqual(answers.first?["id"] as? Int, id)
            return answers.first ?? [:]
        }

        func tell(_ method: String, _ params: [String: Any]) {
            XCTAssertTrue(server.handle(["jsonrpc": "2.0", "method": method, "params": params]).isEmpty)
        }

        func open(_ text: String, uri: String = "untitled:a") {
            tell("textDocument/didOpen", ["textDocument": ["uri": uri, "languageId": "loom", "version": 1, "text": text] as [String: Any]])
        }

        func issues() -> [String: [[String: Any]]] {
            var out: [String: [[String: Any]]] = [:]
            while server.hasWork {
                for message in server.work() {
                    let params = message["params"] as? [String: Any] ?? [:]
                    out[params["uri"] as? String ?? ""] = params["diagnostics"] as? [[String: Any]]
                }
            }
            return out
        }

        func at(_ uri: String, _ line: Int, _ character: Int, _ more: [String: Any] = [:]) -> [String: Any] {
            more.merging(["textDocument": ["uri": uri], "position": ["line": line, "character": character]]) { old, _ in old }
        }
    }

    private func marked(_ source: String) -> (text: String, line: Int, character: Int) {
        let parts = source.components(separatedBy: "‸"), lines = parts[0].components(separatedBy: "\n")
        return (parts.joined(), lines.count - 1, lines[lines.count - 1].utf16.count)
    }

    private func span(_ range: Any?) -> [Int] {
        let range = range as? [String: [String: Any]] ?? [:]
        return [range["start"]?["line"], range["start"]?["character"], range["end"]?["line"], range["end"]?["character"]].map { $0 as? Int ?? -1 }
    }

    private func folder(_ files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("loomc-lsp-\(UUID().uuidString)").appendingPathComponent("Loom")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        for (name, text) in files { try Data(text.utf8).write(to: root.appendingPathComponent(name)) }
        return root.standardizedFileURL.resolvingSymlinksInPath()
    }

    func testMistakesAreReportedWhileTypingAndGoAway() throws {
        let client = Client()
        client.open("Text(\"🙂\"); Txt(\"a\")")
        let first = try XCTUnwrap(client.issues()["untitled:a"]?.first)
        XCTAssertEqual(span(first["range"]), [0, 12, 0, 15])
        XCTAssertEqual(first["severity"] as? Int, 1)
        client.tell("textDocument/didChange", ["textDocument": ["uri": "untitled:a", "version": 2] as [String: Any], "contentChanges": [["range": ["start": ["line": 0, "character": 12], "end": ["line": 0, "character": 15]], "text": "Text"] as [String: Any]]])
        XCTAssertEqual(client.issues()["untitled:a"]?.count, 0)
        client.tell("textDocument/didChange", ["textDocument": ["uri": "untitled:a", "version": 3] as [String: Any], "contentChanges": [["text": "Text("]]])
        XCTAssertEqual(client.issues()["untitled:a"]?.count, 1)
        client.tell("textDocument/didClose", ["textDocument": ["uri": "untitled:a"]])
        XCTAssertEqual(client.issues()["untitled:a"]?.count, 0)
    }

    func testARowThatChangesItsHeightGetsTheWarningOfTheCheck() throws {
        for (height, count) in [(64, 1), (24, 0)] {
            let client = Client()
            client.open("""
            import time
            state rows = [1, 2]
            state details = [:]
            ScrollView {
                List {
                    for row in rows key row {
                        if details[row] == nil {
                            Rect().frame(height: 24).onAppear { details[row] = await time.sleep(250) }
                        } else {
                            Text("Ready").frame(height: \(height))
                        }
                    }
                }
            }.frame(height: 200)
            """)
            let issues = try XCTUnwrap(client.issues()["untitled:a"])
            XCTAssertEqual(issues.count, count)
            for issue in issues {
                XCTAssertEqual(issue["severity"] as? Int, 2)
                XCTAssertEqual((issue["message"] as? String)?.hasPrefix("This list row changes height from 24"), true)
            }
        }
    }

    func testEditsAsRangesGiveTheSameTextAsTheWholeText() {
        var state: UInt64 = 2861
        func next(_ limit: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(limit))
        }
        let pieces = ["a", "é", "e\u{301}", "🙂", "\n", "\r\n", "\r", "👩‍👧", "\"", " ", "Text"]
        var content = LoomServerText(""), expected: [UInt16] = []
        for _ in 0..<3000 {
            let start = next(expected.count + 1), end = min(expected.count, start + next(4))
            let from = content.position(start), to = content.position(end)
            let first = content.offset(from) ?? 0, last = content.offset(to) ?? 0
            let new = (0..<next(3)).map { _ in pieces[next(pieces.count)] }.joined()
            guard first <= last else { continue }
            expected = Array(String(decoding: expected[..<first] + Array(new.utf16) + expected[last...], as: UTF16.self).utf16)
            XCTAssertTrue(content.apply(["range": ["start": from, "end": to], "text": new]))
            XCTAssertEqual(Array(content.text.utf16), expected)
            XCTAssertEqual(content.count, expected.count)
            if expected.count > 60 { (content, expected) = (LoomServerText(""), []) }
        }
        XCTAssertNil(content.offset(["line": -1, "character": 0]))
        XCTAssertEqual(LoomServerText("ab\ncd").offset(["line": 0, "character": 99]), 2)
        XCTAssertEqual(LoomServerText("ab\ncd").offset(["line": 9, "character": 0]), 5)
    }

    func testCompletionArgumentHelpAndHover() throws {
        let client = Client(prelude: "component PanelRow(title, value = \"\") { Text(title) }")
        let (text, line, character) = marked("state count = 1\n/* 🙂 */ PanelR‸\nText(\"a\")")
        client.open(text)
        let answer = try XCTUnwrap(client.ask("textDocument/completion", client.at("untitled:a", line, character))["result"] as? [String: Any])
        let item = try XCTUnwrap((answer["items"] as? [[String: Any]])?.first)
        XCTAssertEqual(item["label"] as? String, "PanelRow")
        XCTAssertEqual(span((item["textEdit"] as? [String: Any])?["range"]), [1, 9, 1, 15])
        let resolved = try XCTUnwrap(client.ask("completionItem/resolve", item)["result"] as? [String: Any])
        XCTAssertTrue(((resolved["documentation"] as? [String: Any])?["value"] as? String)?.contains("PanelRow") == true)

        let call = marked("Text(\"a\").padding(8)\nPanelRow(title: \"a\", ‸)")
        client.open(call.text, uri: "untitled:b")
        let help = try XCTUnwrap(client.ask("textDocument/signatureHelp", client.at("untitled:b", call.line, call.character))["result"] as? [String: Any])
        XCTAssertEqual(help["activeParameter"] as? Int, 1)
        XCTAssertEqual((((help["signatures"] as? [[String: Any]])?.first)?["parameters"] as? [[String: Any]])?.count, 2)
        let hover = try XCTUnwrap(client.ask("textDocument/hover", client.at("untitled:b", 0, 12))["result"] as? [String: Any])
        XCTAssertEqual(span(hover["range"]), [0, 10, 0, 17])
        XCTAssertTrue(((hover["contents"] as? [String: Any])?["value"] as? String)?.hasPrefix("```loom") == true)
    }

    private func names(_ source: String) -> (definition: String?, uses: [String]) {
        let (text, line, character) = marked(source)
        let content = LoomServerText(text), names = LoomDocumentNames(text), units = Array(text.utf16)
        guard let offset = content.offset(["line": line, "character": character]), let reference = names.reference(at: offset), let declaration = names.declaration(of: reference) else { return (nil, []) }
        func place(_ range: Range<Int>) -> String {
            let start = content.position(range.lowerBound)
            return "\(start["line"] ?? -1):\(start["character"] ?? -1) \(String(decoding: units[range], as: UTF16.self))"
        }
        return (place(declaration.range), names.references.filter { $0.name == declaration.name && names.declaration(of: $0) == declaration }.map { place($0.range) })
    }

    func testNamesLeadToTheDeclarationThatIsVisibleThere() {
        func check(_ source: String, _ definition: String?, _ uses: [String], line: UInt = #line) {
            let found = names(source)
            XCTAssertEqual(found.definition, definition, line: line)
            XCTAssertEqual(found.uses, uses, line: line)
        }
        check("state total = 1\nText(\"🙂 \\(tot‸al + 1)\")\nText(\"total\").id(total: 2)", "0:6 total", ["0:6 total", "1:11 total"])
        check("component Row(title) { Text(title‸) }\nstate title = 1\nText(title)", "0:14 title", ["0:14 title", "0:28 title"])
        check("component Row(title) { Text(title) }\nstate title = 1\nText(ti‸tle)", "1:6 title", ["1:6 title", "2:5 title"])
        check("state item = 0\nfor item, i in [1] key item { Text(it‸em); Text(i) }\nText(item)", "1:4 item", ["1:4 item", "1:23 item", "1:35 item"])
        check("state x = 1\nText(map([1], x => x‸ + 1))\nText(x)", "1:14 x", ["1:14 x", "1:19 x"])
        check("func f(a, b) = a + b‸\nstate a = f(1, 2)\nstate b = a", "0:10 b", ["0:10 b", "0:19 b"])
        check("type Item { id: string, next: Ite‸m }\nstate items: [Item] = []", "0:5 Item", ["0:5 Item", "0:30 Item", "1:14 Item"])
        check("state on = false\nToggle(isOn: $o‸n)", "0:6 on", ["0:6 on", "1:14 on"])
        check("state a = 1\nstate b = 2\nText(a == 1 ? b‸ : a)", "1:6 b", ["1:6 b", "2:14 b"])
        check("VStack { let wide = 1; Text(wide‸) }\nText(wide)", "0:13 wide", ["0:13 wide", "0:28 wide"])
        check("Text(\"a\").pad‸ding(8)", nil, [])
        check("Text(unknown‸)", nil, [])
        check("on open(url) { emit(url‸) }", "0:8 url", ["0:8 url", "0:20 url"])
    }

    func testNamesOfBrokenAndRandomTextAreFoundWithoutAStop() {
        var state: UInt64 = 1542
        func next(_ limit: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(limit))
        }
        let pieces = ["component", "func", "state", "let", "for", "in", "on", "type", "enum", "import", "from", "slot", "catch", "a", "b", "Row", "(", ")", "{", "}", "[", "]", "<", ">", "=", "=>", ",", ":", ".", "$", "\"", "\\(", "🙂", "\n", "1", "/*", "*/", "//", "\"x\""]
        for _ in 0..<20_000 {
            let text = (0..<next(24)).map { _ in pieces[next(pieces.count)] }.joined(separator: " ")
            let names = LoomDocumentNames(text), count = text.utf16.count
            for reference in names.references {
                XCTAssertTrue(reference.range.upperBound <= count, text)
                if let declaration = names.declaration(of: reference) { XCTAssertEqual(declaration.name, reference.name) }
            }
            for declaration in names.declarations {
                XCTAssertTrue(declaration.range.upperBound <= count && declaration.extent.upperBound <= count, text)
                XCTAssertTrue(names.references.contains { $0.range == declaration.range && names.declaration(of: $0) == declaration }, "\(declaration.name) in \(text)")
            }
        }
    }

    func testDefinitionsAndReferencesCrossFilesAndThePrelude() throws {
        let root = try folder([
            "parts.loom": "component Tile(text) { Text(text) }\nlet caption = \"Inbox\"",
            "one.loom": "import parts from \"./parts.loom\"\nparts.Tile(text: parts.caption)",
            "two.loom": "import \"./parts.loom\"\nTile(text: \"b\")",
            "other.loom": "component Tile(a) { Text(a) }\nTile(a: 1)"
        ])
        let client = Client(prelude: "component Badge(text) { Text(text) }")
        func uri(_ name: String) -> String { root.appendingPathComponent(name).absoluteString }
        func open(_ name: String) throws { client.open(try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8), uri: uri(name)) }
        try open("one.loom")
        XCTAssertEqual(client.issues()[uri("one.loom")]?.count, 0)
        let definition = try XCTUnwrap(client.ask("textDocument/definition", client.at(uri("one.loom"), 1, 8))["result"] as? [String: Any])
        XCTAssertEqual(definition["uri"] as? String, uri("parts.loom"))
        XCTAssertEqual(span(definition["range"]), [0, 10, 0, 14])
        let references = try XCTUnwrap(client.ask("textDocument/references", client.at(uri("one.loom"), 1, 8, ["context": ["includeDeclaration": true]]))["result"] as? [[String: Any]])
        XCTAssertEqual(Set(references.compactMap { ($0["uri"] as? String)?.components(separatedBy: "/").last }), ["parts.loom", "one.loom", "two.loom"])
        XCTAssertEqual(references.count, 3)

        client.open("component Tile(text, more) { Text(text + more) }\nlet caption = \"Inbox\"", uri: uri("parts.loom"))
        XCTAssertTrue(client.issues()[uri("one.loom")]?.first?["message"] as? String != nil)
        client.tell("textDocument/didClose", ["textDocument": ["uri": uri("parts.loom")]])
        XCTAssertEqual(client.issues()[uri("one.loom")]?.count, 0)

        client.open("Badge(text: \"a\")", uri: "untitled:c")
        XCTAssertTrue(client.ask("textDocument/definition", client.at("untitled:c", 0, 2))["result"] is NSNull)
    }

    func testReferencesStayInTheFolderOfTheDocument() throws {
        let root = try folder(["a.loom": "component Tile(a) { Text(a) }\nTile(a: 1)", "b.loom": "import \"./a.loom\"\nTile(a: 2)"])
        let outside = root.deletingLastPathComponent().appendingPathComponent("outside.loom")
        try Data("import \"./a.loom\"\nTile(a: 3)".utf8).write(to: outside)
        try? FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link.loom"), withDestinationURL: outside)
        XCTAssertEqual(LoomLanguageServer.documentPaths(in: root).filter { $0 != "link.loom" }, ["a.loom", "b.loom"])
        let client = Client(), uri = root.appendingPathComponent("a.loom").absoluteString
        client.open(try String(contentsOf: root.appendingPathComponent("a.loom"), encoding: .utf8), uri: uri)
        let found = client.ask("textDocument/references", client.at(uri, 1, 1))["result"] as? [[String: Any]] ?? []
        XCTAssertEqual(found.compactMap { ($0["uri"] as? String)?.components(separatedBy: "/").last }, ["a.loom", "a.loom", "b.loom"])
    }

    func testADocumentThatIsTooLargeIsRefusedUntilItIsOpenedAgain() {
        let client = Client()
        let half = String(repeating: "a", count: LoomServerText.maxUnits / 2 + 1)
        client.open(half)
        client.tell("textDocument/didChange", ["textDocument": ["uri": "untitled:a", "version": 2] as [String: Any], "contentChanges": [["range": ["start": ["line": 0, "character": 0], "end": ["line": 0, "character": 0]], "text": half] as [String: Any]]])
        XCTAssertTrue((client.issues()["untitled:a"]?.first?["message"] as? String)?.contains("too large") == true)
        client.open("Text(\"a\")")
        XCTAssertEqual(client.issues()["untitled:a"]?.count, 0)
    }

    func testTheErrorsOfAnOpenModuleStayWhenItsImporterBreaks() throws {
        let root = try folder([:])
        let parts = root.appendingPathComponent("parts.loom").absoluteString, main = root.appendingPathComponent("main.loom").absoluteString
        for (broken, own) in [("component Tile(a) { Txt(a) }", 0), ("component Tile(a) { Text(a }", 1)] {
            try Data(broken.utf8).write(to: root.appendingPathComponent("parts.loom"))
            let client = Client()
            func change(_ uri: String, _ text: String) { client.tell("textDocument/didChange", ["textDocument": ["uri": uri, "version": 2] as [String: Any], "contentChanges": [["text": text]]]) }
            client.open(broken, uri: parts)
            client.open("import \"./parts.loom\"\nTile(a: 1)", uri: main)
            XCTAssertEqual(client.issues()[parts]?.count, 1, broken)
            change(main, "import \"./parts.loom\"\nTile(a: ")
            let after = client.issues()
            XCTAssertEqual(after[main]?.count, 1, broken)
            XCTAssertEqual(after[parts]?.count, 1, broken)
            client.tell("textDocument/didClose", ["textDocument": ["uri": main]])
            XCTAssertEqual(client.issues()[parts]?.count, own, broken)
            client.open("import \"./parts.loom\"\nTile(a: 1)", uri: main)
            XCTAssertEqual(client.issues()[parts]?.count, 1, broken)
            change(main, "import \"./parts.loom\"\nTile(a: ")
            change(parts, "component Tile(a) { Text(a) }")
            XCTAssertEqual(client.issues()[parts]?.count, 0, broken)
        }
    }

    func testADocumentWithALostEditIsNotUsedUntilItsWholeTextArrives() throws {
        let client = Client()
        func change(_ change: [String: Any]) { client.tell("textDocument/didChange", ["textDocument": ["uri": "untitled:a", "version": 2] as [String: Any], "contentChanges": [change]]) }
        func isUsed() -> Bool { client.ask("textDocument/documentSymbol", ["textDocument": ["uri": "untitled:a"]])["result"] != nil }
        let refusedRange: [String: Any] = ["range": ["start": ["line": 0, "character": 3], "end": ["line": 0, "character": 1]], "text": "x"]
        for lose in [{ change(refusedRange) }, { _ = client.server.handle(["failure": -32700, "text": "broken"]) }] {
            client.open("Text(\"a\")")
            XCTAssertEqual(client.issues()["untitled:a"]?.count, 0)
            lose()
            XCTAssertTrue((client.issues()["untitled:a"]?.first?["message"] as? String)?.contains("lost an edit") == true)
            XCTAssertFalse(isUsed())
            change(["range": ["start": ["line": 0, "character": 0], "end": ["line": 0, "character": 0]], "text": " "])
            XCTAssertFalse(isUsed())
            change(["text": "Text(\"b\")"])
            XCTAssertTrue(isUsed())
            XCTAssertEqual(client.issues()["untitled:a"]?.count, 0)
        }
    }

    func testAModuleThatChangesOnDiskIsReadAgainWhenADocumentIsSaved() throws {
        let root = try folder(["parts.loom": "component Tile(a) { Text(a) }"])
        let client = Client(), main = root.appendingPathComponent("main.loom").absoluteString
        client.open("import \"./parts.loom\"\nTile(a: 1)", uri: main)
        XCTAssertEqual(client.issues()[main]?.count, 0)
        try Data("component Row(a) { Text(a) }".utf8).write(to: root.appendingPathComponent("parts.loom"))
        client.tell("textDocument/didSave", ["textDocument": ["uri": main]])
        XCTAssertEqual(client.issues()[main]?.count, 1)
    }

    func testABrokenLibraryFileAndTooManyDocumentsAreReported() throws {
        let root = try folder(["main.loom": "Text(\"a\")", "main.libraries.json": "{"])
        let client = Client(), main = root.appendingPathComponent("main.loom").absoluteString
        client.open("Text(\"a\")", uri: main)
        XCTAssertTrue((client.issues()[main]?.first?["message"] as? String)?.hasPrefix("main.libraries.json: ") == true)
        for index in 0..<LoomLanguageServer.maxDocuments { client.open("Text(\"a\")", uri: "untitled:\(index)") }
        let last = client.issues()["untitled:\(LoomLanguageServer.maxDocuments - 1)"]
        XCTAssertTrue((last?.first?["message"] as? String)?.contains("Too many documents") == true)
    }

    func testWaitingMessagesAreBoundedByTheirBytes() {
        let queue = LoomServerQueue(), pushed = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            for _ in 0..<5 { queue.push(["method": "a"], bytes: 8 << 20) }
            pushed.signal()
        }
        XCTAssertEqual(pushed.wait(timeout: .now() + 0.3), .timedOut)
        XCTAssertNotNil(queue.next(wait: true).message)
        XCTAssertEqual(pushed.wait(timeout: .now() + 10), .success)
    }

    func testOutlineAndFormatting() throws {
        let client = Client()
        client.open("state a = 1\ncomponent Row(x) {\nlet y = x\nText(y)\n}\non open { a = 2 }\nRow(x: a)")
        let symbols = try XCTUnwrap(client.ask("textDocument/documentSymbol", ["textDocument": ["uri": "untitled:a"]])["result"] as? [[String: Any]])
        XCTAssertEqual(symbols.compactMap { $0["name"] as? String }, ["a", "Row", "on open"])
        XCTAssertEqual(span(symbols[1]["range"]), [1, 0, 4, 1])
        XCTAssertEqual(span(symbols[1]["selectionRange"]), [1, 10, 1, 13])
        let edits = try XCTUnwrap(client.ask("textDocument/formatting", ["textDocument": ["uri": "untitled:a"], "options": ["tabSize": 2, "insertSpaces": true]])["result"] as? [[String: Any]])
        XCTAssertTrue((edits.first?["newText"] as? String)?.contains("\n  let y = x\n  Text(y)\n}") == true)
    }

    func testRequestsThatTheServerCannotAnswerGetAnError() {
        let client = Client()
        func code(_ message: [String: Any]) -> Int? { (client.server.handle(message).first?["error"] as? [String: Any])?["code"] as? Int }
        XCTAssertEqual(code(["id": 1, "method": "textDocument/unknown"]), -32601)
        XCTAssertEqual(code(["id": "a", "method": "textDocument/hover", "params": ["textDocument": ["uri": "untitled:none"], "position": ["line": 0, "character": 0]]]), -32602)
        XCTAssertEqual(code(["id": 2]), -32600)
        XCTAssertEqual(code(["id": 3, "method": "textDocument/hover", "cancelled": true]), -32800)
        XCTAssertEqual((LoomLanguageServer().handle(["id": 1, "method": "textDocument/hover"]).first?["error"] as? [String: Any])?["code"] as? Int, -32002)
        XCTAssertTrue(client.server.handle(["method": "$/setTrace", "params": ["value": "off"]]).isEmpty)
        XCTAssertTrue(client.server.handle(["id": 5, "result": NSNull()]).isEmpty)
    }

    func testMessagesAreCutFromTheStreamWhereverItIsSplit() {
        let first = LoomServerFrames.frame(["id": 1, "method": "ё🙂"]), second = LoomServerFrames.frame(["id": 2])
        let stream = first + second
        let expected = LoomServerFrames().appending(stream)
        XCTAssertEqual(expected.count, 2)
        for cut in 0...stream.count {
            var frames = LoomServerFrames()
            XCTAssertEqual(frames.append(Data(stream.prefix(cut))) + frames.append(Data(stream.dropFirst(cut))), expected, "\(cut)")
        }
        var large = LoomServerFrames()
        XCTAssertEqual(large.append(Data("Content-Length: 9000000\r\n\r\n".utf8)), [.tooLarge(9_000_000)])
        XCTAssertEqual(large.append(Data(repeating: 65, count: 8_999_999)), [])
        XCTAssertEqual(large.append(Data("A".utf8) + second), [expected[1]])
        for header in ["Content-Length: -1\r\n\r\n", "Content-Length: x\r\n\r\n", "Other: 1\r\n\r\n", String(repeating: "a", count: 5000)] {
            var frames = LoomServerFrames()
            XCTAssertEqual(frames.append(Data(header.utf8)), [.broken])
            XCTAssertEqual(frames.append(second), [])
        }
    }

    private func talk(_ data: Data, closes: Bool = true) -> (code: Int32, answers: [[String: Any]]) {
        let input = Pipe(), output = Pipe(), done = expectation(description: "exit")
        var code: Int32 = -1, received = Data()
        Thread.detachNewThread {
            code = LoomLanguageServer().run(input: input.fileHandleForReading, output: output.fileHandleForWriting)
            output.fileHandleForWriting.closeFile()
        }
        Thread.detachNewThread {
            received = output.fileHandleForReading.readDataToEndOfFile()
            done.fulfill()
        }
        for start in stride(from: 0, to: data.count, by: 1000) { input.fileHandleForWriting.write(Data(data.dropFirst(start).prefix(1000))) }
        if closes { input.fileHandleForWriting.closeFile() }
        wait(for: [done], timeout: 60)
        return (code, LoomServerFrames().appending(received).map(LoomLanguageServer.message))
    }

    func testAWholeSessionThroughPipes() throws {
        let messages: [[String: Any]] = [
            ["id": 1, "method": "initialize", "params": [String: Any]()], ["method": "initialized", "params": [String: Any]()],
            ["method": "textDocument/didOpen", "params": ["textDocument": ["uri": "untitled:a", "version": 1, "text": "Txt(\"🙂\")"] as [String: Any]]],
            ["id": "h", "method": "textDocument/completion", "params": ["textDocument": ["uri": "untitled:a"], "position": ["line": 0, "character": 1]]],
            ["id": 3, "method": "shutdown"], ["method": "exit"]
        ]
        var stream = Data()
        for message in messages { stream += LoomServerFrames.frame(message.merging(["jsonrpc": "2.0"]) { old, _ in old }) }
        let (code, answers) = talk(stream, closes: false)
        XCTAssertEqual(code, 0)
        XCTAssertEqual(answers.compactMap { $0["id"] as? Int }, [1, 3])
        XCTAssertTrue(answers.contains { $0["id"] as? String == "h" && $0["result"] != nil })

        let broken = LoomServerFrames.frame(messages[0]) + Data("Content-Length: 3\r\n\r\n".utf8) + Data([0x7B, 0xFF, 0x7D])
        let refused = talk(broken)
        XCTAssertEqual(refused.code, 1)
        XCTAssertEqual((refused.answers.last?["error"] as? [String: Any])?["code"] as? Int, -32700)
        XCTAssertEqual(talk(Data()).code, 1)
    }

    func testACancelledRequestIsAnsweredOnce() {
        let queue = LoomServerQueue()
        queue.push(["id": 7, "method": "textDocument/hover"])
        queue.push(["id": 8, "method": "textDocument/hover"])
        queue.push(["method": "$/cancelRequest", "params": ["id": 7]])
        queue.push(["method": "$/cancelRequest", "params": ["id": 99]])
        XCTAssertEqual(queue.next(wait: false).message?["cancelled"] as? Bool, true)
        XCTAssertNil(queue.next(wait: false).message?["cancelled"])
        XCTAssertNil(queue.next(wait: false).message)
    }
}

private extension LoomServerFrames {
    func appending(_ data: Data) -> [Item] {
        var frames = self
        return frames.append(data)
    }
}

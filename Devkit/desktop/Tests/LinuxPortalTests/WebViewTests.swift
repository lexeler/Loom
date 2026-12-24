import CLoomHost
import Foundation
import PlatformServices
import XCTest
@testable import LinuxPortal

final class WebViewTests: XCTestCase {
    private static let folder = FileManager.default.temporaryDirectory.appendingPathComponent("loom-web-\(UUID().uuidString)").path
    private static let pages = [
        "one": "<title>One</title><body style='margin:0'><a id=link href=two style='position:absolute;left:0;top:0;width:100px;height:50px'>a</a><script>webkit.messageHandlers.app.postMessage({event: 'ready', raw: typeof window.chrome, count: 1})</script>",
        "two": "<title>Two</title><body style='margin:0'><input id=field oninput='webkit.messageHandlers.app.postMessage({typed: value})' style='position:absolute;left:0;top:0;width:150px;height:40px'>two words",
        "fields": "<title>Fields</title><input id=first><input id=second>",
        "form": "<title>Form</title><body style='margin:0'><input id=field oninput='webkit.messageHandlers.app.postMessage({typed: value})' style='position:absolute;left:0;top:0;width:150px;height:40px'>",
        "frame": "<title>Frame</title><iframe src=one></iframe>",
        "box": "<title>Box</title><script>webkit.messageHandlers.app.postMessage({event: 'boxed'})</script>",
        "ask": "<title>Ask</title><script>webkit.messageHandlers.app.postMessage({event: String(confirm('Sure?')) + typeof prompt('Name')})</script>",
    ]

    override class func tearDown() {
        super.tearDown()
        try? FileManager.default.removeItem(atPath: folder)
    }

    private final class Browser {
        var view: HostWebView!
        var log: [String] = [], messages: [PlatformWebMessage] = []
        var allows: (URL?) -> Bool = { _ in true }

        init(store: PlatformWebStore = .ephemeral, _ change: (PlatformWebViewSetup) -> Void = { _ in }) throws {
            let setup = PlatformWebViewSetup(messageName: "app", store: store)
            setup.loaders = ["site": { url, reply in
                let name = url.lastPathComponent, page = WebViewTests.pages[name]
                var headers = ["Content-Type": "text/html"]
                if name == "box" { headers["Content-Security-Policy"] = "sandbox allow-scripts" }
                reply(.success(PlatformWebResponse(status: page == nil ? 404 : 200, headers: headers, body: Data((page ?? "none").utf8))))
                return nil
            }]
            change(setup)
            let views = HostWebViews(helper: try WebViewTests.helper(), folder: WebViewTests.folder)
            view = views.makeView(setup) { [weak self] in self?.receive($0) } as? HostWebView
        }

        private func receive(_ event: PlatformWebEvent) {
            switch event {
            case let .decide(request, reply): log.append("decide \(request.url?.lastPathComponent ?? "")\(request.isLink ? " link" : "")"); reply(allows(request.url))
            case .started: log.append("started")
            case .committed: log.append("committed")
            case .finished: log.append("finished")
            case let .failed(error, isCommitted): log.append("failed \(error) \(isCommitted)")
            case let .address(url): log.append("address \(url.lastPathComponent)\(url.fragment.map { "#" + $0 } ?? "")")
            case let .title(title): if !title.isEmpty { log.append("title \(title)") }
            case let .message(message): messages.append(message)
            case let .newWindow(url): log.append("window \(url.lastPathComponent)")
            case let .confirm(text, reply): log.append("confirm \(text)"); reply(true)
            default: break
            }
        }

        func load(_ page: String) { _ = view.load(PlatformWebRequest(URL(string: "site://pages/\(page)")!)) }

        func wait(_ what: String = "finished", file: StaticString = #filePath, line: UInt = #line) {
            wait(file: file, line: line) { self.log.contains(what) }
        }

        func wait(file: StaticString = #filePath, line: UInt = #line, _ holds: () -> Bool) {
            let end = Date(timeIntervalSinceNow: 20)
            while !holds(), Date() < end { WebViewTests.turn() }
            XCTAssertTrue(holds(), "\(log) \(messages)", file: file, line: line)
        }

        func ask(_ function: String, isolated: Bool = false) -> Any? {
            var answer: Result<Any?, PlatformWebScriptError>?
            view.call(function, arguments: [:], isolated: isolated) { answer = $0 }
            wait { answer != nil }
            return (try? answer?.get()) ?? nil
        }

        func take() -> [String] { defer { log = [] }; return log.filter { !$0.hasPrefix("title") } }

        func click(_ x: Double, _ y: Double) {
            for kind: UInt32 in 0...2 { view.page?.mouse(kind, at: CGPoint(x: x, y: y), button: 0, clicks: 1, modifiers: 0) }
        }
    }

    private static func turn(for seconds: Double = 0.005) {
        let end = Date(timeIntervalSinceNow: seconds)
        repeat {
            _ = RunLoop.main.run(mode: .default, before: .distantPast)
            Thread.sleep(forTimeInterval: 0.005)
        } while Date() < end
    }

    private static func helper() throws -> String { try XCTUnwrap(ProcessInfo.processInfo.environment["LOOM_WEBKIT"]) }

    override func setUpWithError() throws {
        let environment = ProcessInfo.processInfo.environment
        try XCTSkipUnless(environment["LOOM_WEBKIT"] != nil && (environment["DISPLAY"] ?? environment["WAYLAND_DISPLAY"]) != nil, "needs loom-webkit and a display")
        HostMainQueue.wake = {}
    }

    func testAPageLoadsInTheOrderOfTheContractAndSendsAMessage() throws {
        let browser = try Browser()
        defer { browser.view.close() }
        browser.load("one")
        browser.wait()
        XCTAssertEqual(browser.take(), ["address one", "decide one", "started", "committed", "finished"])
        XCTAssertEqual(browser.messages, [PlatformWebMessage(body: ["event": "ready", "raw": "undefined"], isMainFrame: true, origin: PlatformWebOrigin(scheme: "site", host: "pages", port: nil))])
        XCTAssertEqual(browser.ask("return 2 + 3") as? Int, 5)
        XCTAssertEqual(browser.ask("return typeof (window.webkit || {}).messageHandlers?.app", isolated: true) as? String, "undefined")
        browser.view.reload()
        browser.wait()
        XCTAssertEqual(browser.take(), ["decide one", "started", "committed", "finished"])
    }

    func testAClickedLinkAFragmentAndTheHistory() throws {
        let browser = try Browser()
        defer { browser.view.close() }
        browser.view.page?.send("size", ["width": 200, "height": 100, "scale": 1])
        browser.load("one")
        browser.wait()
        _ = browser.take()
        browser.click(20, 20)
        browser.wait()
        XCTAssertEqual(browser.take(), ["decide two link", "address two", "started", "committed", "finished"])
        browser.view.run("location.hash = 'part'", completion: nil)
        browser.wait("address two#part")
        XCTAssertEqual(browser.take().last, "address two#part")
        XCTAssertEqual(browser.view.history.back.count, 2)
        browser.view.go(to: browser.view.history.back[0])
        browser.wait()
        XCTAssertEqual(browser.view.url?.lastPathComponent, "one")
        XCTAssertEqual(browser.view.history.forward.count, 2)
    }

    func testARefusedLinkStaysOnThePage() throws {
        let browser = try Browser()
        defer { browser.view.close() }
        browser.load("one")
        browser.wait()
        _ = browser.take()
        browser.allows = { _ in false }
        browser.view.run("document.getElementById('link').click()", completion: nil)
        browser.wait("decide two link")
        XCTAssertEqual(browser.ask("return document.title") as? String, "One")
        XCTAssertEqual(browser.take(), ["decide two link"])
        browser.load("two")
        browser.wait("decide two")
        _ = browser.ask("return 1")
        XCTAssertEqual(browser.take(), ["address two", "decide two", "address one"])
    }

    func testTypedAndPastedTextReachThePage() throws {
        let browser = try Browser()
        defer { browser.view.close() }
        browser.view.page?.send("size", ["width": 200, "height": 100, "scale": 1])
        browser.load("two")
        browser.wait()
        browser.view.page?.focus()
        browser.click(20, 20)
        _ = browser.ask("while (document.activeElement.id !== 'field') await new Promise(requestAnimationFrame)")
        for down: UInt32 in [16, 0] { browser.view.page?.key("ж", text: "ж", flags: down) }
        browser.wait { browser.messages.last?.fields["typed"] == "ж" }
        browser.view.page?.send("insert", ["text": "жук"])
        browser.wait { browser.messages.last?.fields["typed"] == "жжук" }
        browser.click(20, 20)
        browser.view.page?.mouse(0, at: CGPoint(x: 30, y: 20), button: 0, clicks: 0, modifiers: 0)
        browser.wait { browser.view.page?.cursor == 2 }
    }

    func testTabEntersThePageAtItsFirstOrLastField() throws {
        for (step, field): (Int32, String) in [(1, "first"), (-1, "second")] {
            let browser = try Browser()
            defer { browser.view.close() }
            browser.view.page?.send("size", ["width": 400, "height": 100, "scale": 1])
            browser.load("fields")
            browser.wait()
            browser.view.page?.focus(step: step)
            browser.wait { browser.ask("return document.hasFocus() && document.activeElement.id") as? String == field }
            browser.view.page?.unfocus()
            browser.wait { browser.ask("return document.hasFocus()") as? Bool == false }
        }
    }

    func testComposedTextReachesTheFieldOfThePage() throws {
        let browser = try Browser()
        defer { browser.view.close() }
        let page = try XCTUnwrap(browser.view.page)
        page.send("size", ["width": 400, "height": 200, "scale": 2])
        browser.load("form")
        browser.wait()
        XCTAssertNil(page.field)
        page.focus()
        browser.click(75, 20)
        browser.wait { page.field != nil }
        let start = try XCTUnwrap(page.field?.caret.minX)
        XCTAssertLessThan(start, 10)
        page.compose("に")
        XCTAssertEqual(page.composed, "に")
        page.commit("日本")
        browser.wait { browser.messages.last?.fields["typed"] == "日本" }
        browser.wait { (page.field?.caret.minX ?? 0) > start + 10 }
        XCTAssertEqual(page.composed, "")
        page.compose("´")
        page.key("'", text: "", flags: 16)
        XCTAssertEqual(page.composed, "´")
        page.key("e", text: "é", flags: 16)
        browser.wait { browser.messages.last?.fields["typed"] == "日本é" }
        XCTAssertEqual(page.composed, "")
        browser.view.run("document.activeElement.blur()", completion: nil)
        browser.wait { page.field == nil }
    }

    func testAFrameAndASandboxedPageHaveNoOrigin() throws {
        let browser = try Browser()
        defer { browser.view.close() }
        browser.load("frame")
        browser.wait { browser.log.contains("finished") && !browser.messages.isEmpty }
        XCTAssertEqual(browser.messages, [PlatformWebMessage(body: ["event": "ready", "raw": "undefined"], isMainFrame: false, origin: PlatformWebOrigin(scheme: "site", host: "pages", port: nil))])
        _ = browser.take()
        browser.messages = []
        browser.load("box")
        browser.wait()
        XCTAssertEqual(browser.messages, [PlatformWebMessage(body: ["event": "boxed"], isMainFrame: true, origin: nil)])
    }

    func testDialogsAreAnsweredAndTextIsFound() throws {
        let browser = try Browser()
        defer { browser.view.close() }
        browser.load("ask")
        browser.wait()
        XCTAssertTrue(browser.log.contains("confirm Sure?"))
        XCTAssertEqual(browser.messages.first?.fields, ["event": "trueobject"])
        _ = browser.take()
        browser.load("two")
        browser.wait()
        for (text, isFound) in [("words", true), ("zebra", false)] {
            var answer: Bool?
            browser.view.find(text, backwards: false) { answer = $0 }
            browser.wait { answer != nil }
            XCTAssertEqual(answer, isFound)
        }
    }

    func testStoresAreSeparateAndAPrivateOneKeepsNothing() throws {
        let id = UUID()
        func value(_ store: PlatformWebStore, writes: Bool) throws -> String? {
            let browser = try Browser(store: store)
            defer { browser.view.close() }
            browser.load("two")
            browser.wait()
            if writes { _ = browser.ask("localStorage.setItem('key', 'kept')") }
            return browser.ask("return String(localStorage.getItem('key'))") as? String
        }
        XCTAssertEqual(try value(.profile(id), writes: true), "kept")
        XCTAssertEqual(try value(.profile(id), writes: false), "kept")
        XCTAssertEqual(try value(.profile(UUID()), writes: false), "null")
        XCTAssertEqual(try value(.ephemeral, writes: true), "kept")
        XCTAssertEqual(try value(.ephemeral, writes: false), "null")
    }

    func testAPageIsDrawnInPixels() throws {
        let browser = try Browser()
        defer { browser.view.close() }
        browser.view.page?.send("size", ["width": 300, "height": 120, "scale": 1.5])
        browser.load("two")
        browser.wait { browser.view.page?.picture.map { loom_image_width($0) == 300 && loom_image_height($0) == 120 } == true }
        XCTAssertEqual(browser.ask("return innerWidth") as? Int, 200)
    }

    func testALockedDownPageLoadsNothing() throws {
        let browser = try Browser { $0.enableLockdown(ephemeral: true) }
        browser.load("one")
        browser.wait("failed other false")
        XCTAssertEqual(browser.take(), ["failed other false"])
    }

    func testAHelperThatEndsFailsItsPagesAndTheNextPageStartsItAgain() throws {
        let browser = try Browser()
        browser.load("one")
        browser.wait()
        _ = browser.take()
        HostWebEngine.shared.send("quit")
        browser.wait("failed other true")
        browser.view.close()
        let next = try Browser()
        defer { next.view.close() }
        next.load("two")
        next.wait()
    }

    func testAMissingHelperLeavesNoWebViews() {
        XCTAssertNil(HostWebViews.installed(environment: ["LOOM_WEBKIT": "/nowhere/loom-webkit"]))
    }

    func testClosingAtAnyTimeIsQuiet() throws {
        for delay in [0, 0.02, 0.1, 0.4] {
            let browser = try Browser()
            browser.load("one")
            Self.turn(for: delay)
            browser.view.close()
            _ = browser.take()
            Self.turn(for: 0.2)
            XCTAssertEqual(browser.log, [])
        }
    }
}

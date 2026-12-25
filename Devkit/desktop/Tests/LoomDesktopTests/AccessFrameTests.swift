@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class AccessFrameTests: XCTestCase {
    private let size = CGSize(width: 200, height: 100)
    private var events: [String] = []

    override func setUp() { prepareDesktopText() }

    private func open(_ source: String, trust: LoomTrust = .app) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: size, state: [:], trust: trust)
        screen.emitted = { name, _ in
            self.events.append(name)
            return true
        }
        screen.frame(size, scale: 1, time: 0)
        return screen
    }

    private func frame(_ screen: Screen, _ label: String) throws -> CGRect {
        try XCTUnwrap(screen.accessNodes().first { $0.label == label }, label).frame
    }

    private let list = """
    VStack(spacing: 0) {
        Rect().frame(width: 200, height: 20)
        ScrollView {
            VStack(spacing: 0) {
                Button { Text("One") }.frame(width: 200, height: 30).onTap { emit("one") }.id("one")
                Button { Text("Two") }.frame(width: 200, height: 30).onTap { emit("two") }
                Button { Text("Three") }.frame(width: 200, height: 30).onTap { emit("three") }
                Rect().frame(width: 200, height: 300)
            }
        }.id("list").frame(width: 200, height: 40)
        Rect().frame(width: 200, height: 40)
    }
    """

    func testAScrollViewCutsItsRowsAndKeepsThoseOutOfSight() throws {
        let screen = try open(list)
        XCTAssertEqual(try frame(screen, "One"), CGRect(x: 0, y: 20, width: 200, height: 30))
        XCTAssertEqual(try frame(screen, "Two"), CGRect(x: 0, y: 50, width: 200, height: 10))
        XCTAssertEqual(try frame(screen, "Three"), .zero)
        screen.runtime.root.forEachDescendant { if $0.style.id == "list" { ($0.scrollOffset.y, _) = (20, $0.invalidateLayout()) } }
        screen.frame(size, scale: 1, time: 1)
        XCTAssertEqual(try frame(screen, "One"), CGRect(x: 0, y: 20, width: 200, height: 10))
        XCTAssertEqual(try frame(screen, "Two"), CGRect(x: 0, y: 30, width: 200, height: 30))
    }

    func testARowOutOfSightCanBePressedAndShown() throws {
        let screen = try open(list)
        let node = try XCTUnwrap(screen.accessNodes().first { $0.label == "Three" })
        XCTAssertTrue(node.allowed.isSuperset(of: [.press, .reveal]))
        screen.perform(node, .press, value: .nan, text: "")
        XCTAssertEqual(events, ["three"])
        screen.perform(node, .reveal, value: .nan, text: "")
        for time in 1...4 { screen.frame(size, scale: 1, time: Double(time)) }
        XCTAssertEqual(try frame(screen, "Three").height, 30)
    }

    func testAClipAndTheWindowCutAView() throws {
        let screen = try open("""
        ZStack(alignment: .topLeading) {
            HStack { Text("Wide").frame(width: 120, height: 20) }.frame(width: 50, height: 20, alignment: .leading).clip()
            Button { Text("Edge") }.frame(width: 60, height: 20).offset(x: 180, y: 50).onTap { emit("edge") }
            Button { Text("Gone") }.frame(width: 60, height: 20).offset(x: 220, y: 50).onTap { emit("gone") }
        }.frame(width: 200, height: 100, alignment: .topLeading)
        """)
        XCTAssertEqual(try frame(screen, "Wide").width, 50)
        XCTAssertEqual(try frame(screen, "Edge"), CGRect(x: 180, y: 50, width: 20, height: 20))
        XCTAssertEqual(try frame(screen, "Gone"), .zero)
    }

    func testOnlyAnAppDocumentGivesTheWholeFrame() throws {
        let source = """
        ScrollView {
            VStack(spacing: 0) {
                Rect().frame(width: 200, height: 80)
                Button { Text("Half") }.frame(width: 200, height: 40).onTap { emit("half") }.accessibilityUnclippedFrame()
                Button { Text("Gone") }.frame(width: 200, height: 40).onTap { emit("gone") }.accessibilityUnclippedFrame()
            }
        }
        """
        let app = try open(source)
        XCTAssertEqual(try frame(app, "Half"), CGRect(x: 0, y: 80, width: 200, height: 40))
        XCTAssertEqual(try frame(app, "Gone"), .zero)
        XCTAssertEqual(try frame(open(source, trust: .untrusted), "Half"), CGRect(x: 0, y: 80, width: 200, height: 20))
    }

    func testTheSegmentsOfAnAppDocumentKeepTheirFrames() throws {
        let source = """
        state tab = 0
        ScrollView { VStack(spacing: 0) { Rect().frame(width: 200, height: 150); Segments(titles: ["Day", "Night"], binding: $tab) } }
        """
        XCTAssertGreaterThan(try frame(open(source), "Night").minY, 100)
        XCTAssertEqual(try frame(open(source, trust: .untrusted), "Night"), .zero)
    }
}

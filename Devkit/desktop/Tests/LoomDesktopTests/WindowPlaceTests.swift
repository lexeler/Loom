import CLoomHost
import LoomCompiler
import LoomCore
import XCTest
@testable import LoomDesktop

final class WindowPlaceTests: XCTestCase {
    private var asked: [Bool?] = []
    private let turn = Desktop.turnFullScreen

    override func setUp() { Desktop.turnFullScreen = { [weak self] in self?.asked.append($0) } }

    override func tearDown() {
        Desktop.turnFullScreen = turn
        (Desktop.layers, Desktop.screen, Desktop.back) = ([], nil, nil)
        (Desktop.main.place, Desktop.main.placeChanged) = (nil, nil)
    }

    private func show(trust: LoomTrust) throws -> Screen {
        let document = try LoomCompiler.compile(#"""
        VStack {
            Button("Toggle") { emit("fullScreen") }.id("toggle")
            Button("On") { emit("fullScreen", true) }.id("on")
            Button("Off") { emit("fullScreen", false) }.id("off")
            Button("Wrong") { emit("fullScreen", "yes") }.id("wrong")
        }
        """#)
        let screen = try Desktop.start(with: Screen(document: document, title: "Film", size: CGSize(width: 300, height: 200), state: [:], trust: trust))
        Desktop.screen = screen
        frame(300, 200, 1, 1)
        return screen
    }

    private func tap(_ ids: String...) throws {
        for id in ids {
            let p = try XCTUnwrap(XCTUnwrap(Desktop.screen).tapPoint(id))
            for kind: UInt32 in 0...2 { mouse(kind, Float(p.x), Float(p.y), 0, 1, 0) }
            frame(300, 200, 1, 1)
        }
    }

    func testADocumentTurnsFullScreen() throws {
        _ = try show(trust: .app)
        try tap("toggle", "on", "off", "wrong")
        XCTAssertEqual(asked, [nil, true, false])
    }

    func testAUserDocumentCannotTurnFullScreen() throws {
        _ = try show(trust: .user)
        try tap("toggle", "on")
        XCTAssertEqual(asked, [])
    }

    func testAWindowThatIsNotOpenLeavesTheOthersAlone() {
        HostWindow(id: 77).setFullScreen(true)
        XCTAssertEqual(asked, [])
        Desktop.main.setFullScreen(true)
        XCTAssertEqual(asked, [true])
    }

    func testAPlaceSurvivesTheHostAndAFile() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        XCTAssertNil(WindowPlace(contentsOf: file))
        for state in WindowPlace.State.allCases {
            let place = WindowPlace(frame: CGRect(x: -20, y: 30.5, width: 640, height: 480), state: state)
            XCTAssertEqual(WindowPlace(place.hosted), place)
            try place.write(to: file)
            XCTAssertEqual(WindowPlace(contentsOf: file), place)
        }
        try Data("{".utf8).write(to: file)
        XCTAssertNil(WindowPlace(contentsOf: file))
    }

    func testAWindowTellsOnlyNewPlaces() {
        var told: [WindowPlace] = []
        Desktop.main.placeChanged = { told.append($0) }
        let small = WindowPlace(frame: CGRect(x: 1, y: 2, width: 300, height: 200))
        let full = WindowPlace(frame: small.frame, state: .fullScreen)
        for place in [small, small, full, small] { Desktop.main.moved(to: place) }
        XCTAssertEqual(told, [small, full, small])
        XCTAssertEqual(Desktop.main.place, small)
    }
}

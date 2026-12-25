@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class TableRowMotionTests: XCTestCase {
    private final class Stage {
        let painter: Painter
        let session: LoomLayoutSession
        let size = CGSize(width: 200, height: 200)

        init(_ source: String, suppressed: Bool) throws {
            let document = try LoomCompiler.compile(source)
            let palette = try Palette(file: nil, name: "Day"), images = try Images(icons: nil, media: nil)
            let type = Typesetter(palette: palette, images: images)
            painter = Painter(type: type, images: images, document: document)
            session = LoomLayoutSession(document: document, measurer: type, visibleRowsOnly: true)
            session.hostRules.suppressesRowMotion = suppressed
            painter.follow(session)
        }

        func find(_ id: String) -> Element? {
            func find(_ e: Element) -> Element? { e.style.id == id ? e : e.children.lazy.compactMap(find).first }
            return find(session.runtime.root)
        }

        @discardableResult
        func draw(_ time: Double, _ changes: [String: Value] = [:]) -> Double? {
            for (name, value) in changes { session.runtime.set(name, value) }
            let root = session.layout(in: size)
            painter.time = time
            return painter.paint(root, size: size, background: Ink(1, 1, 1))
        }

        func top(_ id: String) throws -> CGFloat {
            try painter.shown(try XCTUnwrap(find(id), id)).look.frame.minY
        }
    }

    private let source = """
    meta structuralAnimation = 1
    state items = [1, 2, 3]
    ScrollView { List(spacing: 0) { for item in items key item {
        Rect().frame(height: 20).fillWidth().id("\\(item)")
    } } }.fillWidth().height(80).id("scroll")
    """

    func testSuppressRowMotionHoldsPushedRowsAtTheirNewPlaces() throws {
        let half = LoomCurve(kind: .timing("easeOut"), duration: 1, delay: 0).progress(at: 0.5)
        for suppress in [false, true] {
            let stage = try Stage(source, suppressed: suppress)
            XCTAssertNil(stage.draw(0))
            XCTAssertEqual(stage.draw(1, ["items": .list([.int(9), .int(1), .int(2), .int(3)])]) == nil, suppress)
            XCTAssertEqual(stage.draw(1.5) == nil, suppress)
            let halfway = try stage.top("1")
            if suppress {
                XCTAssertEqual(halfway, 20, accuracy: 1e-6, "\(suppress)")
            } else {
                XCTAssertEqual(halfway, 20 * half, accuracy: 1e-6, "\(suppress)")
                XCTAssertGreaterThan(halfway, 0, "\(suppress)")
                XCTAssertLessThan(halfway, 20, "\(suppress)")
            }
        }
    }
}

#if LOOM_PORTABLE
@testable import LoomDesktop
@testable import LoomRenderer
import CLoomHost
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomUI
import XCTest

final class ListMembersTests: XCTestCase {
    private static var paint: () -> Void = {}
    private static let size = CGSize(width: 100, height: 100)
    private static let plain = """
    state rows = range(0, 40)
    ScrollView { List(spacing: 0) { for row in rows key row {
        Rect().fill(row == 1 ? "#ff0000" : row == 30 ? "#00ff00" : "#0000ff").frame(width: 100, height: 20)
    } } }.frame(height: 100).background("#ffffff")
    """
    private static let clear = """
    state rows = range(0, 40)
    ScrollView { List(spacing: 0) { for row in rows key row {
        ZStack { Rect().fill(row == 3 ? "#ff0000" : "#0000ff").frame(width: 40, height: 20) }.frame(width: 100, height: 20)
    } } }.frame(height: 100).background("#ffffff")
    """

    override func setUp() {
        super.setUp()
        DesktopStage.install()
    }

    override func tearDown() {
        LoomView.makeSurface = nil
        LoomHostMotion.now = { LoomHostClock.now }
        LoomHostMotion.onNeedsFrame = nil
        super.tearDown()
    }

    private func view(_ source: String) throws -> LoomView {
        LoomView(document: try LoomCompiler.compile(source), context: LoomUIContext(theme: .light, localize: { $0 }), frame: CGRect(origin: .zero, size: Self.size), trust: .app)
    }

    private func picture(_ view: LoomView, at times: Double...) throws -> TestPNG.Picture { try picture(view, times) }

    private func picture(_ view: LoomView, _ times: [Double]) throws -> TestPNG.Picture {
        let screen = try XCTUnwrap(view.surface as? Screen)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        Self.paint = { times.forEach { screen.frame(ListMembersTests.size, scale: 1, time: $0) } }
        defer {
            Self.paint = {}
            try? FileManager.default.removeItem(at: file)
        }
        XCTAssertTrue(loom_host_capture(file.path, Float(Self.size.width), Float(Self.size.height), 1, { _, _, _, _ in ListMembersTests.paint() },
                                        { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
        return try XCTUnwrap(TestPNG.decode(Data(contentsOf: file)))
    }

    private func moving(_ source: String, _ key: Int, to index: Int, prepare: (LoomView) -> Void) throws -> LoomView {
        let view = try view(source)
        view.structuralAnimation = 1
        view.lazyKeep = 100
        prepare(view)
        _ = try picture(view, at: 1)
        XCTAssertTrue(view.runtime.applyListOps("rows", [.move(key: .int(key), to: index)]))
        view.updateNow()
        return view
    }

    private func color(_ picture: TestPNG.Picture, _ x: Int, _ y: Int) -> [Int] {
        let color = picture.rgb(x, y)
        return [color.r, color.g, color.b]
    }

    func testARowThatLeavesTheScreenFadesWhereItWas() throws {
        for fades in [true, false] {
            func shown(_ times: Double...) throws -> TestPNG.Picture {
                let view = try moving(Self.plain, 1, to: 30) { $0.fadesOffscreenListMoves = fades }
                return try picture(view, times)
            }
            XCTAssertEqual(color(try shown(10), 50, 30), [255, 0, 0], "\(fades)")
            let middle = color(try shown(10, 10.5), 50, 22)
            XCTAssertEqual(middle[0], 255, "\(fades) \(middle)")
            if fades {
                XCTAssertTrue((100...230).contains(middle[1]), "\(middle)")
            } else {
                XCTAssertEqual(middle[1], 255, "\(middle)")
            }
            XCTAssertEqual(color(try shown(10, 11.5), 50, 30), [0, 0, 255], "\(fades)")
        }
    }

    func testARowThatComesOntoTheScreenFadesInItsPlace() throws {
        for fades in [true, false] {
            func shown(_ times: Double...) throws -> TestPNG.Picture {
                let view = try moving(Self.plain, 30, to: 1) { $0.fadesOffscreenListMoves = fades }
                return try picture(view, times)
            }
            XCTAssertEqual(color(try shown(10), 50, 10), [0, 0, 255], "\(fades)")
            let middle = color(try shown(10, 10.5), 50, 24)
            XCTAssertEqual(middle[1], 255, "\(fades) \(middle)")
            if fades {
                XCTAssertTrue((30...180).contains(middle[0]), "\(middle)")
            } else {
                XCTAssertEqual(middle[0], 0, "\(middle)")
            }
            XCTAssertEqual(color(try shown(10, 11.5), 50, 30), [0, 255, 0], "\(fades)")
        }
    }

    func testAMovingRowWithABackdropIsDrawnAboveTheOthersOnIt() throws {
        for backdrop in ["accent", "nothingOfThisName", nil] {
            func shown(_ times: Double...) throws -> TestPNG.Picture {
                let view = try moving(Self.clear, 3, to: 1) { $0.listMoveBackdrop = backdrop }
                return try picture(view, times)
            }
            let middle = try shown(10, 10.5), lifted = backdrop == "accent"
            XCTAssertEqual(color(middle, 50, 40), lifted ? [255, 0, 0] : [0, 0, 255], "\(backdrop ?? "none")")
            XCTAssertEqual(color(middle, 90, 40) == [255, 255, 255], !lifted, "\(backdrop ?? "none") \(color(middle, 90, 40))")
            let end = try shown(10, 11.5)
            XCTAssertEqual(color(end, 90, 30), [255, 255, 255], "\(backdrop ?? "none")")
            XCTAssertEqual(color(end, 50, 30), [255, 0, 0], "\(backdrop ?? "none")")
        }
    }

    func testAMovingRowOfAHorizontalListIsDrawnAboveTheOthersToo() throws {
        for backdrop in ["accent", nil] {
            func shown(_ times: Double...) throws -> TestPNG.Picture {
                let view = try moving("""
                state rows = range(0, 40)
                ScrollView(.horizontal) { HList(spacing: 0) { for row in rows key row {
                    ZStack { Rect().fill(row == 3 ? "#ff0000" : "#0000ff").frame(width: 20, height: 40) }.frame(width: 20, height: 100)
                } } }.frame(width: 100, height: 100).background("#ffffff")
                """, 3, to: 1) { $0.listMoveBackdrop = backdrop }
                return try picture(view, times)
            }
            let middle = try shown(10, 10.5), lifted = backdrop == "accent"
            XCTAssertEqual(color(middle, 40, 50), lifted ? [255, 0, 0] : [0, 0, 255], backdrop ?? "none")
            XCTAssertEqual(color(middle, 40, 90) == [255, 255, 255], !lifted, backdrop ?? "none")
            XCTAssertEqual(color(try shown(10, 11.5), 30, 50), [255, 0, 0], backdrop ?? "none")
        }
    }

    func testContentOfARigidRowStaysWithItsRow() throws {
        for rigid in [true, false] {
            let view = try view("""
            state tall = false
            ScrollView { List(spacing: 0) { for row in range(0, 10) key row {
                HStack(spacing: 0) { Rect().fill("#000000").frame(width: 10, height: 10) }.frame(width: 100, height: row == 0 && tall ? 60 : 20)
            } } }.frame(height: 100).background("#ffffff")
            """)
            view.structuralAnimation = 1
            view.rigidListRows = rigid
            _ = try picture(view, at: 1)
            view.runtime.set("tall", .bool(true))
            view.updateNow()
            let start = try picture(view, at: 10)
            let at = (0..<100).first { y in (0..<100).contains { x in color(start, x, y) == [0, 0, 0] } }
            XCTAssertEqual(at, rigid ? 25 : 5, "\(rigid)")
        }
    }

    func testAListedFrameIsNotRoundedToPixels() throws {
        let source = "ZStack(alignment: .topLeading) { Rect().fill(\"#000000\").frame(width: 10, height: 10).offset(x: 10.5).id(\"dot\") }.fillWidth().fillHeight().background(\"#ffffff\")"
        for ids in [[], ["dot"]] as [Set<String>] {
            let view = try view(source)
            view.fractionalLayerFrameIDs = ids
            let edge = color(try picture(view, at: 1), 10, 5)[0]
            XCTAssertEqual(edge == 0 || edge == 255, ids.isEmpty, "\(ids) \(edge)")
        }
    }
}
#endif

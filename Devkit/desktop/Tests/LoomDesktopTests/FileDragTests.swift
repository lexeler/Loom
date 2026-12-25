import CLoomHost
import LoomCore
import XCTest
@testable import LoomDesktop
@testable import LoomRenderer

final class FileDragTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")
    private var file = ""
    private var added: [String] = []
    private var retitle: (String) -> Void = { _ in }
    private var shown: [CGRect] = []
    private var widths: [Int] = []
    private let system = (add: FileDrag.add, show: FileDrag.show)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("a photo.png").path
        try Data([1]).write(to: URL(fileURLWithPath: file))
        let page = folder.appendingPathComponent("page.loom")
        try """
        title "Page"
        state files = []
        state count = 0
        state secret = false
        VStack(alignment: .leading) {
            Rect().fill("red").frame(width: 200, height: 40).onDrag { emit("dragFiles", files) }.onTap { count += 1 }.preventsCapture(secret).id("row")
            Button("Count") { count += 1 }.id("count")
            Image("").background("red").frame(width: 120, height: 40).padding(leading: 40).rotation(180).onDrag { emit("dragFiles", files) }.onTap { count += 1 }.id("turned")
        }
        """.write(to: page, atomically: true, encoding: .utf8)
        retitle = Desktop.retitle
        Desktop.retitle = { _ in }
        FileDrag.add = { [unowned self] in
            added.append($0)
            return true
        }
        FileDrag.show = { [unowned self] picture, frame in
            shown.append(frame)
            widths.append(Int(loom_image_width(picture.id)))
        }
        Desktop.screen = try Desktop.start(with: Screen(Options([page.path])))
        frame(400, 300, 1, 1)
    }

    override func tearDown() {
        (FileDrag.add, FileDrag.show) = system
        Desktop.endDocuments()
        Desktop.retitle = retitle
        try? FileManager.default.removeItem(at: folder)
    }

    private func point(_ id: String) throws -> (Float, Float) {
        let p = try XCTUnwrap(XCTUnwrap(Desktop.holder(of: id)).tapPoint(id))
        return (Float(p.x), Float(p.y))
    }

    private func count() -> Int? { Desktop.document?.runtime.value(of: "count")?.asInt }

    func testADocumentDragsTheFilesThatExist() throws {
        let screen = try XCTUnwrap(Desktop.document), missing = folder.appendingPathComponent("gone.png").path
        XCTAssertEqual(screen.emitted?("dragFiles", [.list([.string(missing), .string(file), .string("")])]), true)
        XCTAssertEqual(screen.emitted?("dragFiles", [.string(folder.path)]), true)
        XCTAssertEqual(added, [file, folder.path])
        added = []
        XCTAssertEqual(screen.emitted?("dragFiles", [.string(missing)]), false)
        XCTAssertEqual(screen.emitted?("dragFiles", []), false)
        XCTAssertEqual(added, [])
    }

    func testOnDragAsksForTheFiles() throws {
        let screen = try XCTUnwrap(Desktop.document)
        screen.runtime.set("files", .list([.string(file)]))
        let (x, y) = try point("row")
        mouse(0, x, y, 0, 0, 0)
        mouse(1, x, y, 0, 1, 0)
        XCTAssertEqual(added, [])
        mouse(0, x + 12, y, 1, 0, 0)
        XCTAssertEqual(Set(added), [file])
        let row = try XCTUnwrap(screen.element(withId: "row"))
        XCTAssertEqual(shown.first, screen.window(row).bounds(CGRect(origin: .zero, size: row.frame.size)))
        XCTAssertEqual(shown.first?.size, CGSize(width: 200, height: 40))
    }

    func testAPaddedViewIsDraggedByItsPicture() throws {
        let screen = try XCTUnwrap(Desktop.document), whole = try XCTUnwrap(screen.element(withId: "turned")).layoutFrameInRoot
        screen.runtime.set("files", .list([.string(file)]))
        let (x, y) = try point("turned")
        mouse(0, x, y, 0, 0, 0)
        mouse(1, x, y, 0, 1, 0)
        mouse(0, x + 12, y, 1, 0, 0)
        let frame = try XCTUnwrap(shown.first)
        XCTAssertEqual(frame.minX, whole.minX + 40, accuracy: 0.001)
        XCTAssertEqual(frame.minY, whole.minY, accuracy: 0.001)
        XCTAssertEqual(frame.width, 80, accuracy: 0.001)
        XCTAssertEqual(frame.height, 40, accuracy: 0.001)
        XCTAssertEqual(widths.first, 80)
    }

    func testAHostAndAProtectedViewShowNoPicture() throws {
        let screen = try XCTUnwrap(Desktop.document)
        screen.runtime.set("files", .list([.string(file)]))
        let (x, y) = try point("row")
        XCTAssertTrue(Desktop.dragFiles([file]))
        screen.runtime.set("secret", .bool(true))
        frame(400, 300, 1, 1)
        mouse(1, x, y, 0, 1, 0)
        mouse(0, x + 12, y, 1, 0, 0)
        XCTAssertEqual(Set(added), [file])
        XCTAssertEqual(shown, [])
    }

    func testNoTapFollowsAFileDrag() throws {
        for id in ["row", "count"] {
            let (x, y) = try point(id)
            mouse(0, x, y, 0, 0, 0)
            mouse(1, x, y, 0, 1, 0)
            mouse(4, 0, 0, 0, 0, 0)
            mouse(2, x, y, 0, 1, 0)
        }
        XCTAssertEqual(count(), 0)
        let (x, y) = try point("count")
        for kind: UInt32 in 0...2 { mouse(kind, x, y, 0, 1, 0) }
        XCTAssertEqual(count(), 1)
    }

    func testNothingStartsWithoutAHeldButton() {
        FileDrag.add = system.add
        XCTAssertFalse(Desktop.dragFiles([file]))
    }
}

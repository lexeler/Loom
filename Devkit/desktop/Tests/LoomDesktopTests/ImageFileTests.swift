import CLoomHost
import Foundation
import XCTest
@testable import LoomDesktop
@testable import LoomRenderer

final class ImageFileTests: XCTestCase {
    func testIconManifestRecognizesSVGExtensionsWithoutChangingTheFilename() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let names = ["lower": "Icon.svg", "upper": "Upper.SVG", "mixed": "Mixed.sVg"]
        let svg = Data(#"<svg width="9" height="7" viewBox="0 0 9 7"><path d="M0 0H9V7Z"/></svg>"#.utf8)
        for file in names.values { try svg.write(to: folder.appendingPathComponent(file)) }
        let manifest = names.mapValues { ["file": $0] }
        try JSONEncoder().encode(manifest).write(to: folder.appendingPathComponent("icons.json"))

        let images = try Images(icons: folder, media: nil)
        for name in names.keys.sorted() {
            guard case let .vector(vector, _)? = images.art(name) else {
                XCTFail("Expected vector icon for \(name)")
                continue
            }
            XCTAssertEqual(vector.size, CGSize(width: 9, height: 7))
        }
    }

    func testPicturesOfADocumentOpenBeforeTheyAreDrawn() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("icons"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let devkit = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }
        let sample = devkit.appendingPathComponent("media/fixtures/sample.png")
        for name in ["icons/later.png", "icons/unused.png", "avatar.png"] { try FileManager.default.copyItem(at: sample, to: folder.appendingPathComponent(name)) }
        try #"<svg width="9" height="7" viewBox="0 0 9 7"><path d="M0 0H9V7Z"/></svg>"#.write(to: folder.appendingPathComponent("icons/shape.svg"), atomically: true, encoding: .utf8)
        try #"{"later": {"file": "later.png"}, "unused": {"file": "unused.png"}}"#.write(to: folder.appendingPathComponent("icons/icons.json"), atomically: true, encoding: .utf8)
        try #"{"user:*": "avatar.png"}"#.write(to: folder.appendingPathComponent("media.json"), atomically: true, encoding: .utf8)
        let page = folder.appendingPathComponent("page.loom")
        try """
        state open = false
        VStack { Text("Hi"); if open { Image("later"); Image("user:1"); Image("user:2"); Image("shape"); Image("missing"); Image("../avatar") } }
        """.write(to: page, atomically: true, encoding: .utf8)
        let screen = try Screen(Options([page.path, "--icons", folder.appendingPathComponent("icons").path, "--media", folder.appendingPathComponent("media.json").path]))
        XCTAssertEqual(Set(screen.images.handles.keys.map { URL(fileURLWithPath: $0).lastPathComponent }), ["later.png", "avatar.png"])
        guard case .vector? = screen.images.art("shape") else { return XCTFail("Expected a vector icon") }
    }

    func testAClosedScreenGivesBackEveryPictureItOpened() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let devkit = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }
        let sample = devkit.appendingPathComponent("media/fixtures/sample.png")
        let files = (0..<12).map { "photo-\($0).png" }
        for file in files { try FileManager.default.copyItem(at: sample, to: folder.appendingPathComponent(file)) }
        try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: files.map { ($0, $0) })).write(to: folder.appendingPathComponent("media.json"))
        let page = folder.appendingPathComponent("chat.loom")
        try #"ScrollView { VStack { for row in range(12) { HStack { Image("photo-\(row).png").frame(width: 40, height: 40); Text("Message \(row)") } } } }"#
            .write(to: page, atomically: true, encoding: .utf8)
        func openAndClose() throws -> (opened: [UInt32], closed: () -> [UInt32], screen: () -> Screen?) {
            let screen = try Screen(Options([page.path, "--media", folder.appendingPathComponent("media.json").path]))
            var closed: [UInt32] = []
            screen.images.close = { closed.append($0); loom_image_close($0) }
            screen.frame(CGSize(width: 300, height: 800), scale: 1, time: 0)
            return (screen.images.handles.values.sorted(), { closed.sorted() }, { [weak screen] in screen })
        }
        for _ in 0..<20 {
            let round = try openAndClose()
            XCTAssertNil(round.screen())
            XCTAssertEqual(round.opened.count, 12)
            XCTAssertEqual(round.closed(), round.opened)
        }
    }

    func testAScreenFreedAfterItsWindowKeepsThePicturesOfTheNextWindow() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let devkit = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { path, _ in path.deletingLastPathComponent() }
        try FileManager.default.copyItem(at: devkit.appendingPathComponent("media/fixtures/sample.png"), to: folder.appendingPathComponent("cover.png"))
        try #"{"cover": "cover.png"}"#.write(to: folder.appendingPathComponent("media.json"), atomically: true, encoding: .utf8)
        let page = folder.appendingPathComponent("page.loom"), picture = folder.appendingPathComponent("out.png")
        try #"Image("cover").frame(width: 60, height: 60)"#.write(to: page, atomically: true, encoding: .utf8)
        let options = try Options([page.path, "--media", folder.appendingPathComponent("media.json").path, "--size", "100x100", "--shot", picture.path])
        var closed: [UInt32] = []
        func shot() throws -> Data {
            let screen = try Screen(options)
            screen.images.close = { closed.append($0) }
            XCTAssertTrue(try Desktop.run(screen, options))
            return try Data(contentsOf: picture)
        }
        let first = try shot()
        for _ in 0..<3 { XCTAssertEqual(try shot(), first) }
        XCTAssertEqual(closed, [])
    }
}

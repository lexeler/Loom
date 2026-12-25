#if LOOM_CAPTURE
import CLoomHost
import Foundation
import LoomCompiler
import LoomCore
@testable import LoomDesktop
@testable import LoomRenderer
import XCTest

final class ScreenPictureSetTests: XCTestCase {
    private static var referenceDraw: (() -> Void)?

    func testRowsInFirstFrameUpdatesCannotUndoPictureWorkload() throws {
        let document = try LoomCompiler.compile("state rows = [[\"id\": 0, \"title\": \"Old\"]]\nText(\"Rows\")")
        var base = Scenario()
        base.update["rows"] = .list([.record(["id": .int(1), "title": .string("First")]), .record(["id": .int(2), "title": .string("Second")])])
        let variant = ScreenPictureSet.Variant(dark: false, wide: false, long: false, rtl: false)
        let values = variant.scenario(base, document: document)
        XCTAssertNil(values.update["rows"])
        for (name, count) in [("none", 0), ("one", 1), ("many", 20_000)] {
            let made = CheckData.state(name, document: document, mock: values.state)
            XCTAssertEqual(made.rows, count)
            XCTAssertEqual(made.state["rows"]?.asList?.count, count)
            if count > 0 { XCTAssertEqual(made.state["rows"]?.asList?.first?.fields?["title"]?.asString, "First") }
        }
        XCTAssertEqual(base.update["rows"]?.asList?.count, 2)
    }

    func testLongTextPreservesIDsLinksAndFormatArguments() throws {
        let document = try LoomCompiler.compile("state heading = \"Heading\"\nstate rows = [[\"id\": \"stable\", \"title\": \"Hi %@\", \"body\": \"https://example.com\"]]\nText(heading)")
        let variant = ScreenPictureSet.Variant(dark: true, wide: false, long: true, rtl: true)
        let values = variant.scenario(Scenario(), document: document)
        XCTAssertEqual(values.theme, "dark")
        XCTAssertTrue(values.rightToLeft)
        XCTAssertNotEqual(values.state["heading"]?.asString, "Heading")
        guard case let .list(rows)? = values.state["rows"], case let .record(row)? = rows.first,
              let title = row["title"]?.asString else { return XCTFail("missing row title") }
        XCTAssertEqual(row["id"]?.asString, "stable")
        XCTAssertEqual(row["body"]?.asString, "https://example.com")
        XCTAssertGreaterThan(title.count, "Hi %@".count)
        XCTAssertEqual(title.components(separatedBy: "%@").count, 2)
    }

    func testPictureDirectoryIsNeverReusedAndJSONMustBeSeparate() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertThrowsError(try ScreenPictureSet(directory))
        XCTAssertThrowsError(try Options(["a.loom", "--pictures", directory.path]))
        XCTAssertThrowsError(try Options(["a.loom", "--check", "--pictures", directory.path, "--json", directory.appendingPathComponent("inside.json").path]))
        let fresh = directory.appendingPathComponent("Shots"), alias = directory.appendingPathComponent("shots").appendingPathComponent("light-narrow-normal-ltr-none.png")
        XCTAssertThrowsError(try Options(["a.loom", "--check", "--pictures", fresh.path, "--json", alias.path]))
        let existing = directory.appendingPathComponent("report.json")
        try Data("preserve".utf8).write(to: existing)
        XCTAssertThrowsError(try Options(["a.loom", "--check", "--pictures", fresh.path, "--json", existing.path]))
        XCTAssertEqual(try Data(contentsOf: existing), Data("preserve".utf8))
    }

    func testEagerRowsAreCappedInOrdinaryCheckAndAllPictures() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("eager.loom"), output = directory.appendingPathComponent("pictures")
        try """
        state rows = [["id": 0, "title": "Row"]]
        VStack(spacing: 0) {
            for row in rows key row.id {
                Rect().frame(width: 8, height: 2)
            }
        }
        """.write(to: file, atomically: true, encoding: .utf8)
        let options = try Options([file.path, "--check", "--data", "many", "--steps", "close", "--pictures", output.path])
        let report = try ScreenCheck.run(file, options: options)
        XCTAssertEqual(report.runs.map(\.rows), [CheckData.manyBuilt])
        let entries = try XCTUnwrap(report.pictures)
        XCTAssertEqual(entries.count, 16)
        XCTAssertTrue(entries.allSatisfy { $0.rows == CheckData.manyBuilt && $0.frame == 44 })
    }

    func testCheckProducesRealPicturesOnlyWhenRequested() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("screen.loom"), output = directory.appendingPathComponent("pictures")
        try """
        ZStack(alignment: .topLeading) {
            Rect().fill("#d41f38").fillWidth().fillHeight()
            ZStack {}.frame(width: 100, height: 100).glass(radius: 10, tint: [1, 1, 1, 1], tintAlpha: 0.6).offset(x: 20, y: 20)
        }.fillWidth().fillHeight()
        """.write(to: file, atomically: true, encoding: .utf8)
        let args = [file.path, "--check", "--data", "none", "--steps", "open"]
        let plain = try ScreenCheck.run(file, options: Options(args))
        XCTAssertNil(plain.pictures)
        let options = try Options(args + ["--pictures", output.path])
        let report = try ScreenCheck.run(file, options: options)
        let entries = try XCTUnwrap(report.pictures)
        XCTAssertEqual(Set(entries.map(\.path)).count, 16)
        XCTAssertTrue(entries.allSatisfy { $0.rows == 0 && $0.step == "open" && $0.frame == 44 })
        XCTAssertEqual(report.runs.count, plain.runs.count)
        XCTAssertEqual(report.text, plain.text)
        let image = try XCTUnwrap(TestPNG.decode(Data(contentsOf: output.appendingPathComponent("dark-wide-long-ltr-none.png"))))
        XCTAssertEqual(image.width, 1080)
        XCTAssertEqual(image.height, 720)
        let center = image.rgb(540, 360)
        XCTAssertEqual([center.r, center.g, center.b], [212, 31, 56])
        let glass = image.rgb(60, 60)
        XCTAssertNotEqual([glass.r, glass.g, glass.b], [center.r, center.g, center.b])
        let reference = try nativeReference(file, image: directory.appendingPathComponent("native-reference.png"))
        XCTAssertEqual(reference.rgba, image.rgba)
        XCTAssertThrowsError(try ScreenCheck.run(file, options: options))
    }

    private func nativeReference(_ file: URL, image: URL) throws -> TestPNG.Picture {
        let previousCapturing = GlassHost.capturing, previousInstant = PressFades.areInstant
        GlassHost.capturing = true
        PressFades.areInstant = true
        defer {
            Self.referenceDraw = nil
            GlassHost.capturing = previousCapturing
            PressFades.areInstant = previousInstant
        }
        let options = try Options([file.path, "--theme", "Night", "--size", "1080x720"])
        var screen: Screen?
        var failure: Error?
        Self.referenceDraw = {
            do {
                if screen == nil { screen = try Screen(options) }
                screen?.frame(CGSize(width: 1080, height: 720), scale: 1, time: 1.75)
            } catch { failure = error }
        }
        let captured = loom_host_capture(image.path, 1080, 720, 1, { _, _, _, _ in ScreenPictureSetTests.referenceDraw?() },
                                         { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false })
        if let failure { throw failure }
        XCTAssertTrue(captured)
        return try XCTUnwrap(TestPNG.decode(Data(contentsOf: image)))
    }
}
#endif

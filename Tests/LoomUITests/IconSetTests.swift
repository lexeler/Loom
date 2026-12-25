import AppKit
import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI

final class IconSetTests: XCTestCase {
    private var named: ((String) -> LoomImage?)!

    override func setUp() {
        super.setUp()
        named = LoomImageNames.named
    }

    override func tearDown() {
        LoomImageNames.named = named
        super.tearDown()
    }

    private let square = #"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" viewBox="0 0 20 20"><path d="M0 0h20v20H0z"/></svg>"#
    private let corner = #"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" viewBox="0 0 20 20"><path d="M0 0h4v4H0z"/></svg>"#

    private func layer(_ icons: [String: String], official: Bool = false) -> LoomSkinIcons.Layer {
        LoomSkinIcons.Layer(id: "test", official: official, icons: icons)
    }

    private func set(_ icons: [String: String]) throws -> LoomIconSet {
        let result = try LoomSkinIcons.compile([layer(icons)])
        return try LoomIconSet(bytes: try XCTUnwrap(result.table))
    }

    private func dot() -> LoomImage {
        LoomImage(NSImage(size: NSSize(width: 20, height: 20), flipped: false) { _ in
            NSColor.black.setFill()
            NSRect(x: 8, y: 8, width: 4, height: 4).fill()
            return true
        })
    }

    func testCompileKeepsValidIconsAndReportsEachBrokenOne() throws {
        let tall = #"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="400" viewBox="0 0 20 400"><path d="M0 0h20v20H0z"/></svg>"#
        let path = "M0 0" + String(repeating: "L1 1", count: 9_000)
        let busy = #"<svg xmlns="http://www.w3.org/2000/svg" width="20" height="20" viewBox="0 0 20 20"><path d=""# + path + #""/></svg>"#
        let result = try LoomSkinIcons.compile([layer(["good": square, "broken": "<svg", "tall": tall, "busy": busy, "html": "<html/>"])])
        XCTAssertEqual(result.names, ["good"])
        XCTAssertEqual(Set(result.failures.keys), ["icon.broken", "icon.tall", "icon.busy", "icon.html"])
        XCTAssertTrue(result.failures["icon.tall"]?.contains("1 to 128 points") == true)
        let table = try LoomVectorTable(bytes: try XCTUnwrap(result.table), limits: .skinIcon)
        XCTAssertEqual(table.names, ["good"])
    }

    func testCompileRefusesPackagesOverTheLimits() throws {
        let many = Dictionary(uniqueKeysWithValues: (0...LoomSkinIcons.imported.count).map { ("icon\($0)", square) })
        XCTAssertThrowsError(try LoomSkinIcons.compile([layer(many)]))
        XCTAssertNoThrow(try LoomSkinIcons.compile([layer(many, official: true)]))
        XCTAssertThrowsError(try LoomSkinIcons.compile([layer(["../escape": square])]))
        let large = square.replacingOccurrences(of: "<path", with: String(repeating: " ", count: 40 << 10) + "<path")
        XCTAssertEqual(try LoomSkinIcons.compile([layer(["large": large])]).failures.keys.sorted(), ["icon.large"])
        XCTAssertNil(try LoomSkinIcons.compile([layer([:])]).table)
    }

    func testChildIconsReplaceTheParentsAndABrokenChildKeepsTheParentIcon() throws {
        let result = try LoomSkinIcons.compile([
            LoomSkinIcons.Layer(id: "base", official: true, icons: ["search": corner, "gear": corner]),
            LoomSkinIcons.Layer(id: "child", official: false, icons: ["search": square, "gear": "<svg/>"]),
        ])
        let table = try LoomVectorTable(bytes: try XCTUnwrap(result.table), limits: .skinIcon)
        XCTAssertEqual(table.names, ["gear", "search"])
        XCTAssertEqual(table.vector(named: "search"), try LoomSkinIcons.vector(square))
        XCTAssertEqual(table.vector(named: "gear"), try LoomSkinIcons.vector(corner))
        XCTAssertEqual(Array(result.failures.keys), ["icon.gear"])
    }

    func testIconSetCachesImagesAndEachSetHasItsOwnIdentity() throws {
        let first = try set(["search": square])
        let second = try set(["search": square])
        XCTAssertNotEqual(first.identity, second.identity)
        XCTAssertThrowsError(try LoomIconSet(bytes: [UInt8](repeating: 0, count: LoomVectorTable.maxIconSetBytes + 1))) {
            XCTAssertTrue($0 is LoomIconSet.FormatError)
            XCTAssertFalse($0 is LoomIconCatalog.FormatError)
        }
        let image = try XCTUnwrap(first.image(named: "search"))
        XCTAssertTrue(first.image(named: "search") == image)
        XCTAssertNil(first.image(named: "gear"))
        XCTAssertEqual(first.cachedImages, 1)
        XCTAssertEqual(second.cachedImages, 0)
        XCTAssertEqual(image.size, NSSize(width: 20, height: 20))
        let shared = LoomIconRaster.shared.statistics
        XCTAssertNotNil(image.cgImage(scale: 2))
        XCTAssertEqual(LoomIconRaster.shared.statistics, shared)
        XCTAssertThrowsError(try LoomIconSet(bytes: Array("LVT2".utf8) + [1, 0, 0, 0]))
    }

    private func coverage(_ view: LoomView, _ id: String) throws -> CGFloat {
        let layer = try XCTUnwrap(view.element(id: id)?.renderObject as? ImageLayer)
        let image = try XCTUnwrap(layer.contents as! CGImage?)
        let rep = NSBitmapImageRep(cgImage: image)
        var covered = 0
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 { covered += 1 }
        }
        return CGFloat(covered) / CGFloat(rep.pixelsWide * rep.pixelsHigh)
    }

    func testDocumentsResolveTheThemeIconSetFirstAndFollowASwitch() throws {
        let name = "Icon_Test_\(UUID().uuidString.prefix(8))"
        let bundled = dot()
        LoomImageNames.named = { $0 == name ? bundled : nil }
        let source = """
        VStack {
            Image("\(name)").frame(width: 20, height: 20).id("icon")
        }
        """
        var theme = LoomTheme.light
        let skinned = try set([name: square])
        theme.icons = skinned
        let view = LoomView(document: try LoomCompiler.compile(source), theme: theme, frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        view.updateNow()
        XCTAssertGreaterThan(try coverage(view, "icon"), 0.9)

        var plain = LoomTheme.light
        plain.icons = nil
        let other = LoomView(document: try LoomCompiler.compile(source), theme: plain, frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        other.updateNow()
        XCTAssertLessThan(try coverage(other, "icon"), 0.2)

        view.theme = plain
        view.updateNow()
        XCTAssertLessThan(try coverage(view, "icon"), 0.2)
        theme.icons = try set([name: corner])
        view.theme = theme
        view.updateNow()
        XCTAssertLessThan(try coverage(view, "icon"), 0.2)
        XCTAssertGreaterThan(try coverage(view, "icon"), 0.01)
        view.theme = LoomTheme.light.withIcons(skinned)
        view.updateNow()
        XCTAssertGreaterThan(try coverage(view, "icon"), 0.9)
    }

    func testThemeIconSetTakesPrecedenceOverSystemSymbols() throws {
        guard #available(macOS 11.0, *) else { return }
        var theme = LoomTheme.light
        theme.icons = try set(["gearshape": square])
        let view = LoomView(document: try LoomCompiler.compile(#"Image("gearshape").frame(width: 20, height: 20).id("icon")"#), theme: theme, frame: NSRect(x: 0, y: 0, width: 100, height: 100))
        view.updateNow()
        XCTAssertGreaterThan(try coverage(view, "icon"), 0.9)
    }
}

private extension LoomTheme {
    func withIcons(_ icons: LoomIconSet?) -> LoomTheme {
        var theme = self
        theme.icons = icons
        return theme
    }
}

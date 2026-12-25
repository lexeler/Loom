@testable import LoomDesktop
@testable import LoomRenderer
import LoomCore
import XCTest
#if LOOM_PORTABLE
import LoomUI
#endif

final class ImageMaskTests: XCTestCase {
    private let content = """
    ZStack {
        Rect().fill("red")
        Rect().fill("blue").frame(width: 35, height: 18).offset(x: 11, y: 3)
    }.frame(width: 120, height: 90)
    """

    private func withIcon(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 120 60">
          <path d="M0 0H120L55 60H0Z" fill="red"/>
          <path d="M75 35H120V60H75Z" fill="blue" fill-opacity=".4"/>
        </svg>
        """
        try svg.write(to: directory.appendingPathComponent("Wedge.svg"), atomically: true, encoding: .utf8)
        try body(directory)
    }

    private func shot(_ suffix: String, icons: URL, content: String? = nil, configure: (Screen) -> Void = { _ in }) throws -> Data {
        let document = icons.appendingPathComponent("mask.loom")
        let file = icons.appendingPathComponent(UUID().uuidString + ".png")
        let source = content ?? "ZStack { \(self.content)\(suffix) }.frame(width: 140, height: 110)"
        try source.write(to: document, atomically: true, encoding: .utf8)
        let options = try Options([document.path, "--size", "140x110", "--scale", "1", "--icons", icons.path, "--shot", file.path])
        let screen = try Screen(options)
        configure(screen)
        XCTAssertTrue(try Desktop.run(screen, options))
        return try Data(contentsOf: file)
    }

    func testVectorImageMaskUsesTheAssetAlphaOverTheWholeGroup() throws {
        try withIcon { icons in
            let image = try shot(#".mask(image: "icon.Wedge")"#, icons: icons)
            let view = try shot(#".mask { Image("icon.Wedge").frame(width: 120, height: 90) }"#, icons: icons)
            XCTAssertNotEqual(view, try shot("", icons: icons))
            XCTAssertEqual(image, view)
        }
    }

    #if LOOM_PORTABLE
    func testThemeBitmapMaskKeepsAlphaInDayAndNight() throws {
        let width = 120, height = 90
        let name = "theme:RibbonMask"
        let frame = ".frame(width: 120, height: 90)"
        let fill = ##"Rect().fill("#ffffff")"## + frame
        let mask = #".mask(image: "theme:RibbonMask", slice: "stretch")"#
        let reference = ##"Image("theme:RibbonMask").tint("#ffffff").contentMode("stretch")"## + frame
        let groupedFill = "ZStack { \(fill) }" + frame

        try withIcon { icons in
            for dark in [false, true] {
                var theme = dark ? LoomTheme.dark : LoomTheme.light
                theme.imageScale = 2
                let pixels: [UInt8] = (0..<(width * height)).flatMap { index -> [UInt8] in
                    let stripe = index % width / 40
                    let alpha: UInt8 = stripe == 1 ? 128 : (stripe == (dark ? 2 : 0) ? 255 : 0)
                    return [0, 0, 0, alpha]
                }
                let bitmap = try XCTUnwrap(LoomPixelImage.made(width: width, height: height, bytesPerRow: width * 4, pixels: pixels))
                theme.images = { $0 == name ? bitmap : nil }

                func render(_ body: String) throws -> TestPNG.Picture {
                    let source = "ZStack { Rect().fill(\"#000000\")\n\(body) }.frame(width: 140, height: 110)"
                    let data = try shot("", icons: icons, content: source) { $0.wear(theme) }
                    return try XCTUnwrap(TestPNG.decode(data))
                }

                let expected = try render(reference)
                let solid = try render(fill + mask)
                let grouped = try render(groupedFill + mask)
                let samples = [30, 70, 110]
                XCTAssertEqual(expected.rgb(samples[dark ? 2 : 0], 55).r, 255)
                XCTAssertEqual(expected.rgb(samples[dark ? 0 : 2], 55).r, 0)
                XCTAssertTrue((1..<255).contains(expected.rgb(samples[1], 55).r))
                for x in samples {
                    let reference = expected.rgb(x, 55)
                    XCTAssertTrue(solid.rgb(x, 55) == reference)
                    let pixel = grouped.rgb(x, 55)
                    XCTAssertTrue(abs(pixel.r - reference.r) <= 1 && abs(pixel.g - reference.g) <= 1 && abs(pixel.b - reference.b) <= 1)
                }
            }
        }
    }
    #endif

    func testMissingImageAndUnsupportedVectorSliceLeaveContentVisible() throws {
        try withIcon { icons in
            let plain = try shot("", icons: icons)
            XCTAssertEqual(try shot(#".mask(image: "icon.Missing")"#, icons: icons), plain)
            XCTAssertEqual(try shot(#".mask(image: "icon.Wedge", slice: "nine 8")"#, icons: icons), plain)
        }
    }
}

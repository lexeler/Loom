#if !canImport(CoreText)
import Foundation
import LoomCore
import LoomUI
import XCTest

final class PortableTextMetricsTests: XCTestCase {
    private final class WideShaper: LoomTextShaper {
        func clusters(of text: String, style: LoomClusterStyle) -> [LoomGlyphCluster] {
            LoomEstimatedTextShaper().clusters(of: text, style: style).map {
                LoomGlyphCluster(range: $0.range, advance: $0.advance * 2, rightToLeft: $0.rightToLeft)
            }
        }
    }

    private let spec = FontSpec(size: 13)

    private func font(_ size: CGFloat) -> LoomFont {
        LoomFont(name: "MetricTest", size: size, ascender: size - 0.5, descender: -3.2, capHeight: size - 4)
    }

    override func setUp() {
        super.setUp()
        let previous = LoomTextShapers.current
        LoomTextShapers.current = LoomEstimatedTextShaper()
        LoomTextMetrics.setHostFonts { size, _ in self.font(size) }
        addTeardownBlock {
            LoomTextShapers.current = previous
            LoomTextMetrics.setHostFonts(nil)
        }
    }

    func testFramesFollowParagraphGeometryAndTruncation() {
        for text in ["first line\nsecond line", "Hello   ", "שלום עולם", "Cafe\u{301} 東京 🐣", "A\tB"] {
            let label = LoomCoreTextBackend.Label(text, font: font(13))
            for width: CGFloat in [24, 80, 240] {
                for limit: Int? in [nil, 0, 1, 2] {
                    let expected = TextSystem.shapeAttributedParagraph(label, width: width, lineLimit: limit).lines.map(\.frame)
                    let frames = LoomTextMetrics.lineFrames(text, font: spec, width: width, lineLimit: limit)
                    XCTAssertEqual(frames, expected, "\(text) \(width) \(String(describing: limit))")
                    XCTAssertFalse(frames.isEmpty)
                    if let limit, limit > 0 { XCTAssertLessThanOrEqual(frames.count, limit) }
                }
            }
        }
        let rows = LoomTextMetrics.lineFrames("one\ntwo", font: spec, width: 240)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.map(\.height), [15, 15])
        XCTAssertEqual(rows.map(\.minY), [13, 29])
        XCTAssertTrue(LoomTextMetrics.lineFrames("", font: spec, width: 80).isEmpty)
        XCTAssertTrue(LoomTextMetrics.lineFrames("one", font: spec, width: 0).isEmpty)
        XCTAssertTrue(LoomTextMetrics.lineFrames("one", font: spec, width: .infinity).isEmpty)
    }

    func testRichFramesRespectTheFontOfEachRun() {
        let text = "one LARGE two"
        var sized = LoomRun(location: 4, length: 5)
        sized.size = 26
        let rich = LoomRichText(string: text, runs: [sized])
        let label = LoomCoreTextBackend.Label(spans: [
            .init("one ", font: font(13)), .init("LARGE", font: font(26)), .init(" two", font: font(13)),
        ])
        for width: CGFloat in [50, 180] {
            XCTAssertEqual(LoomTextMetrics.lineFrames(rich, font: spec, width: width), TextSystem.shapeAttributedParagraph(label, width: width).lines.map(\.frame))
        }
        XCTAssertNotEqual(LoomTextMetrics.lineFrames(rich, font: spec, width: 180), LoomTextMetrics.lineFrames(text, font: spec, width: 180))
        let plain = LoomRichText(string: text, runs: [])
        XCTAssertEqual(LoomTextMetrics.lineFrames(plain, font: spec, width: 80), LoomTextMetrics.lineFrames(text, font: spec, width: 80))
        var unsupported = sized
        unsupported.badge = true
        XCTAssertTrue(LoomTextMetrics.lineFrames(LoomRichText(string: text, runs: [unsupported]), font: spec, width: 80).isEmpty)
    }

    func testContainerHasTheTextViewPaddingAndWraps() {
        let text = "one two three four five six"
        let wide = LoomTextMetrics.containerSize(text, font: spec)
        let narrow = LoomTextMetrics.containerSize(text, font: spec, width: 60)
        XCTAssertEqual(wide, LoomTypesetter.Text(text, font: font(13)).layoutSize)
        XCTAssertEqual(narrow, LoomTypesetter.Text(text, font: font(13)).containerSize(width: 60))
        XCTAssertGreaterThan(wide.width, narrow.width)
        XCTAssertLessThanOrEqual(narrow.width, 60)
        XCTAssertGreaterThan(narrow.height, wide.height)
        XCTAssertEqual(LoomTextMetrics.containerSize("", font: spec).width, 10)
        XCTAssertGreaterThan(LoomTextMetrics.containerSize("", font: spec).height, 0)
        XCTAssertEqual(LoomTextMetrics.containerSize(text, font: spec, width: 4), CGSize(width: 4, height: wide.height * 22))
    }

    func testTheSameTextUsesTheCurrentShaper() {
        let before = LoomTextMetrics.lineFrames("one", font: spec, width: 100)
        LoomTextShapers.current = WideShaper()
        let after = LoomTextMetrics.lineFrames("one", font: spec, width: 100)
        XCTAssertEqual(before.count, 1)
        XCTAssertEqual(after.count, 1)
        XCTAssertGreaterThan(after[0].width, before[0].width)
    }

    func testLineHeightAndFramesTrackTheHostFont() {
        XCTAssertEqual(LoomTextMetrics.singleLineHeight(spec), 16)
        XCTAssertEqual(TextSystem.singleLineHeight(for: font(13)), 16)
        let previous = LoomTextMetrics.lineFrames("one", font: spec, width: 100)
        LoomTextMetrics.setHostFonts { size, _ in LoomFont(name: "Tall", size: size, ascender: 19.7, descender: -5.2, capHeight: 15) }
        XCTAssertEqual(LoomTextMetrics.singleLineHeight(spec), 26)
        let updated = LoomTextMetrics.lineFrames("one", font: spec, width: 100)
        XCTAssertEqual(previous.first?.height, 15)
        XCTAssertEqual(updated.first?.height, 24)
        XCTAssertNotEqual(previous, updated)
    }
}
#endif

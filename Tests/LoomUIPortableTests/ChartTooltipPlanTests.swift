import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class ChartTooltipPlanTests: XCTestCase {
    private let data = ChartData(x: [1, 2, 3], series: [
        ChartSeries(id: "a", name: "Joined", color: nil, darkColor: nil, values: [30, 20, 5]),
        ChartSeries(id: "b", name: "Left", color: nil, darkColor: nil, values: [10, 20, 5]),
    ])

    private func width(_ text: String, _ bold: Bool) -> CGFloat { CGFloat(text.count) * (bold ? 7 : 6) }

    private func tooltip(_ type: ChartType, index: Int = 0, _ change: (inout ChartOptions) -> Void = { _ in }) throws -> ChartTooltip {
        var options = ChartOptions()
        options.xFormat = .timeOfDay
        change(&options)
        return try XCTUnwrap(ChartTooltip(data: data, type: type, options: options, visible: [true, true], zoomed: false, index: index))
    }

    func testTooltipRetriesFailedImagesAndReusesOnlyTheCurrentProfile() {
        var previous: TooltipKey<String>?
        var images: [String?] = []
        func show(_ space: String, scale: CGFloat = 2, theme: Int = 1, succeeds: Bool = true) {
            let key = TooltipKey(index: 1, pieSum: 0, type: .line, zoomed: false, options: ChartOptions(),
                                 visibleMask: [true, true], themeIdentity: theme, scale: scale, space: space)
            key.update(replacing: &previous, data: data) { content, density, profile -> String? in
                XCTAssertEqual(content.rows.count, 2)
                XCTAssertEqual(density, scale)
                XCTAssertEqual(profile, space)
                return succeeds ? profile : nil
            } present: { images.append($0) }
        }
        show("sRGB")
        show("sRGB")
        show("P3", succeeds: false)
        XCTAssertNil(previous)
        XCTAssertEqual(images, ["sRGB", nil])
        show("P3")
        show("P3")
        show("P3", scale: 1)
        show("P3", scale: 1, theme: 2)
        XCTAssertEqual(images, ["sRGB", nil, "P3", "P3", "P3"])
    }

    func testFilteredTooltipClearsOnceWithoutDrawing() {
        let hidden = TooltipKey(index: 1, pieSum: 0, type: .line, zoomed: false, options: ChartOptions(),
                                visibleMask: [false, false], themeIdentity: 1, scale: 2, space: "sRGB")
        var previous: TooltipKey<String>?
        var clears = 0
        for _ in 0..<2 {
            hidden.update(replacing: &previous, data: data) { _, _, _ -> Int? in
                XCTFail("No visible series")
                return nil
            } present: { image in
                XCTAssertNil(image)
                clears += 1
            }
        }
        XCTAssertEqual(clears, 1)
        XCTAssertEqual(previous, hidden)
    }

    func testGlassRowsWithSharesAndAnArrow() throws {
        let drawing = ChartTooltipDrawing(try tooltip(.percent) { $0.zoomToPie = true }, glass: true, textWidth: width)
        XCTAssertEqual(drawing.layout.size, CGSize(width: 151, height: 74))
        XCTAssertEqual(drawing.marks, [
            .text("1:00", bold: true, ink: .text, baseline: CGPoint(x: 16, y: 23)),
            .text("›", bold: true, ink: .secondary, baseline: CGPoint(x: 131, y: 23)),
            .text("75%", bold: true, ink: .softText, baseline: CGPoint(x: 26, y: 41)),
            .text("Joined", bold: false, ink: .softText, baseline: CGPoint(x: 61, y: 41)),
            .text("30", bold: true, ink: .series(0), baseline: CGPoint(x: 121, y: 41)),
            .text("25%", bold: true, ink: .softText, baseline: CGPoint(x: 26, y: 59)),
            .text("Left", bold: false, ink: .softText, baseline: CGPoint(x: 61, y: 59)),
            .text("10", bold: true, ink: .series(1), baseline: CGPoint(x: 121, y: 59)),
        ])
    }

    func testClassicRowsWithATotalAlignTheirValues() throws {
        let drawing = ChartTooltipDrawing(try tooltip(.stackedBars, index: 2), glass: false, textWidth: width)
        XCTAssertEqual(drawing.layout.size, CGSize(width: 98, height: 88))
        XCTAssertEqual(drawing.marks, [
            .text("3:00", bold: true, ink: .secondary, baseline: CGPoint(x: 12, y: 21)),
            .text("Joined", bold: false, ink: .secondary, baseline: CGPoint(x: 12, y: 39)),
            .text("5", bold: true, ink: .series(0), baseline: CGPoint(x: 79, y: 39)),
            .text("Left", bold: false, ink: .secondary, baseline: CGPoint(x: 12, y: 57)),
            .text("5", bold: true, ink: .series(1), baseline: CGPoint(x: 79, y: 57)),
            .text("Total", bold: false, ink: .secondary, baseline: CGPoint(x: 12, y: 75)),
            .text("10", bold: true, ink: .text, baseline: CGPoint(x: 72, y: 75)),
        ])
    }

    func testTheCurrencySignStandsBeforeItsValue() throws {
        let drawing = ChartTooltipDrawing(try tooltip(.bars) {
            $0.currency = "XTR"
            $0.rate = 2
        }, glass: false, textWidth: width)
        XCTAssertEqual(drawing.layout.size.width, 158)
        XCTAssertEqual(drawing.marks, [
            .text("1:00", bold: true, ink: .secondary, baseline: CGPoint(x: 12, y: 21)),
            .text("Revenue", bold: false, ink: .secondary, baseline: CGPoint(x: 12, y: 39)),
            .currency("XTR", ink: .series(0), origin: CGPoint(x: 121, y: 30)),
            .text("30", bold: true, ink: .series(0), baseline: CGPoint(x: 132, y: 39)),
            .text("Revenue in USD", bold: false, ink: .secondary, baseline: CGPoint(x: 12, y: 57)),
            .text("~$60.0", bold: true, ink: .text, baseline: CGPoint(x: 104, y: 57)),
        ])
    }

    func testAPieSliceHasNoTitle() throws {
        let slice = try XCTUnwrap(ChartTooltip(data: data, options: ChartOptions(), zoomed: false, pieSeries: 1, sum: 35))
        let drawing = ChartTooltipDrawing(slice, glass: true, textWidth: width)
        XCTAssertEqual(drawing.marks, [
            .text("Left", bold: false, ink: .softText, baseline: CGPoint(x: 16, y: 23)),
            .text("35", bold: true, ink: .series(1), baseline: CGPoint(x: 76, y: 23)),
        ])
    }

    func testTargetOfAHoveredSliceOrSample() throws {
        let plot = CGRect(x: 16, y: 40, width: 200, height: 100)
        let slices = [
            ChartPieSlice(seriesIndex: 0, sum: 12, fraction: 0.4, startAngle: 1, endAngle: 2, percentText: "40%"),
            ChartPieSlice(seriesIndex: 2, sum: 18, fraction: 0.6, startAngle: 2, endAngle: 3, percentText: "60%"),
        ]
        let slice = try XCTUnwrap(ChartTooltipTarget(slice: 1, in: slices, plotRect: plot))
        XCTAssertEqual(slice.index, 2)
        XCTAssertEqual(slice.pieSum, 18)
        XCTAssertEqual(slice.anchorX, 50)
        XCTAssertNil(ChartTooltipTarget(slice: nil, in: slices, plotRect: plot))
        XCTAssertNil(ChartTooltipTarget(slice: 2, in: slices, plotRect: plot))
        XCTAssertNil(ChartTooltipTarget(slice: 0, in: [], plotRect: plot))
        XCTAssertNil(ChartTooltipTarget(slice: 1, in: [slices[0]], plotRect: plot))

        let viewport = ChartPlotViewport(range: 0...1, left: 0...30, right: nil, leftTicks: [], rightTicks: [])
        let overlay = try XCTUnwrap(ChartPlotOverlay(data: data, type: .line, dualAxis: false, visibleMask: [true, true], hoveredIndex: 1, plotRect: plot, viewport: viewport))
        let sample = ChartTooltipTarget(overlay, plotRect: plot)
        XCTAssertEqual(sample.index, 1)
        XCTAssertEqual(sample.pieSum, 0)
        XCTAssertEqual(sample.anchorX, 116)
    }

    func testTheTooltipTurnsToTheFreeSideOnWholePixels() throws {
        func frame(_ anchor: CGFloat, scale: CGFloat = 2) throws -> CGRect {
            let slices = [ChartPieSlice(seriesIndex: 0, sum: 1, fraction: 1, startAngle: 0, endAngle: 1, percentText: "100%")]
            let target = try XCTUnwrap(ChartTooltipTarget(slice: 0, in: slices, plotRect: CGRect(x: 0, y: 0, width: anchor * 4, height: 1)))
            return target.frame(size: CGSize(width: 90, height: 44), plotRect: CGRect(x: 16, y: 40, width: 300, height: 150), containerWidth: 332, scale: scale)
        }
        XCTAssertEqual(try frame(50.4), CGRect(x: 58, y: 45, width: 90, height: 44))
        XCTAssertEqual(try frame(50.4, scale: 1), CGRect(x: 58, y: 45, width: 90, height: 44))
        XCTAssertEqual(try frame(50.75).minX, 58.5)
        XCTAssertEqual(try frame(50.75, scale: 1).minX, 58)
        XCTAssertEqual(try frame(150).minX, 52)
    }
}

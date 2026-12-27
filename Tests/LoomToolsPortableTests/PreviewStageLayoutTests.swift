import Foundation
@testable import LoomTools
import XCTest

final class PreviewStageLayoutTests: XCTestCase {
    private let bounds = CGSize(width: 900, height: 600)

    private func layout(_ preset: LoomPreviewDevicePreset, width: CGFloat? = nil, zoom: CGFloat = 1, in pane: CGSize? = nil) -> PreviewStageLayout {
        PreviewStageLayout(bounds: pane ?? bounds, preset: preset, previewWidth: width, zoom: zoom)
    }

    func testFitFillsThePaneAtEveryZoom() {
        for zoom: CGFloat in [0.5, 1, 2] {
            let fit = layout(.fit, zoom: zoom), whole = CGRect(origin: .zero, size: bounds)
            XCTAssertEqual([fit.stage, fit.body], [whole, whole])
            XCTAssertEqual([fit.preview.size, fit.bodyBounds.size], Array(repeating: CGSize(width: 900 / zoom, height: 600 / zoom), count: 2))
            XCTAssertEqual([fit.header.height, fit.corner], [0, 0])
        }
    }

    func testPanelKeepsItsHeaderAndALargeStageStartsAtThePadding() {
        let panel = layout(.floatingPanel, zoom: 0.5)
        XCTAssertEqual([panel.stage, panel.header, panel.body, panel.preview],
                       [CGRect(x: 360, y: 173, width: 180, height: 254), CGRect(x: 0, y: 0, width: 180, height: 14),
                        CGRect(x: 0, y: 14, width: 180, height: 240), CGRect(x: 0, y: 0, width: 360, height: 480)])
        XCTAssertEqual(panel.bodyBounds, panel.preview)
        XCTAssertEqual([panel.corner, panel.bodyCorner], [14, 0])
        let widget = layout(.widgetLarge, zoom: 2, in: CGSize(width: 300, height: 200))
        XCTAssertEqual(widget.stage, CGRect(x: 18, y: 18, width: 580, height: 640))
        XCTAssertEqual([widget.corner, widget.bodyCorner], [18, 9])
    }

    func testSheetWidthIsLimitedByThePaneOnlyWhenItWasChosen() {
        let narrow = CGSize(width: 336, height: 400), chosen = layout(.wide640, width: 640, zoom: 2, in: narrow)
        XCTAssertEqual(chosen.preview.size, CGSize(width: 150, height: 182))
        XCTAssertEqual(chosen.stage, CGRect(x: 18, y: 18, width: 300, height: 364))
        XCTAssertEqual([layout(.wide640, zoom: 2, in: narrow).preview.width, layout(.widgetCompact, width: 640, zoom: 2, in: narrow).preview.width], [640, 290])
    }

    func testTinyPaneStillLaysOutAUsableDocument() {
        for preset in LoomPreviewDevicePreset.allCases {
            let size = layout(preset, width: preset.size?.width, in: .zero).preview.size
            XCTAssertGreaterThanOrEqual(min(size.width, size.height), 120, preset.rawValue)
        }
    }

    func testWidthPicksThePresetAndZoomIsLimited() {
        let widths: [(CGFloat, LoomPreviewDevicePreset)] = [(320, .compact320), (380.9, .sheet380), (479.1, .panel480), (640, .wide640), (500, .sheet380), (321, .sheet380)]
        for (width, preset) in widths {
            XCTAssertEqual(PreviewStageLayout.preset(forWidth: width, current: .floatingPanel), preset, "\(width)")
        }
        XCTAssertEqual(PreviewStageLayout.preset(forWidth: nil, current: .panel480), .fit)
        XCTAssertNil(PreviewStageLayout.preset(forWidth: nil, current: .sidePanel), "a device keeps its preset")
        XCTAssertEqual([0, 0.5, 1.15, 9].map(PreviewStageLayout.zoom), [0.5, 0.5, 1.15, 2])
    }

    func testTheLabelsStayInThePane() {
        func label(_ target: CGRect, size: CGSize = CGSize(width: 120, height: 16), in pane: CGSize? = nil) -> CGRect {
            PreviewStageLayout.inspectorLabel(size: size, target: target, in: pane ?? bounds)
        }
        XCTAssertEqual(label(CGRect(x: 100, y: 200, width: 50, height: 30)), CGRect(x: 100, y: 174, width: 120, height: 20))
        XCTAssertEqual(label(CGRect(x: 100, y: 10, width: 50, height: 30)), CGRect(x: 100, y: 46, width: 120, height: 20), "no room above")
        XCTAssertEqual(label(CGRect(x: 880, y: 0, width: 50, height: 600)), CGRect(x: 772, y: 572, width: 120, height: 20))
        XCTAssertEqual(label(CGRect(x: -40, y: 200, width: 50, height: 30), size: CGSize(width: 400, height: 16), in: CGSize(width: 200, height: 600)), CGRect(x: 8, y: 174, width: 184, height: 20))
        XCTAssertEqual(PreviewStageLayout.performanceLabel(width: 100, in: bounds), CGRect(x: 774, y: 8, width: 116, height: 22))
        XCTAssertEqual(PreviewStageLayout.performanceLabel(width: 400, in: CGSize(width: 200, height: 100)), CGRect(x: 8, y: 8, width: 184, height: 22))
    }
}

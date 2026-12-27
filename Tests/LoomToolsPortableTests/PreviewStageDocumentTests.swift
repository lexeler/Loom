import Foundation
import LoomCompiler
@_spi(LoomTools) import LoomCore
@testable import LoomTools
@_spi(LoomTools) import LoomUI
import XCTest

final class PreviewStageDocumentTests: XCTestCase {
    private var stage = PreviewStageState(preset: .floatingPanel, size: CGSize(width: 640, height: 640))
    private var outcomes: [PreviewStageState.Outcome] = []
    private let preview = LoomHostView(frame: .zero)
    private var view: LoomView!

    override func setUpWithError() throws {
        view = LoomView(document: try LoomCompiler.compile(EditorChromeDocuments.previewStage, trust: .app),
                        frame: CGRect(origin: .zero, size: stage.size), media: { [preview] _, _ in LoomHostedControl(preview) }, trust: .app)
        view.onEmit = { [unowned self] name, args in outcomes.append(stage.handle(name, args)) }
        show()
    }

    private func show(dark: Bool = false) {
        for (name, value) in stage.values(dark: dark) { view.runtime.set(name, value) }
        view.updateNow()
    }

    private func frame(_ id: String) -> CGRect? { view.element(id: id).map(view.renderedFrame) }

    func testTheStageAndThePreviewSitWhereTheLayoutSays() {
        for (preset, zoom) in [(LoomPreviewDevicePreset.fit, CGFloat(1)), (.floatingPanel, 1), (.widgetCompact, 2), (.compact320, 0.5), (.sidePanel, 1)] {
            (stage.preset, stage.zoom) = (preset, zoom)
            show()
            let layout = stage.layout
            XCTAssertEqual(frame("stage.frame"), layout.stage, preset.rawValue)
            XCTAssertEqual(frame("stage.preview"), layout.body.offsetBy(dx: layout.stage.minX, dy: layout.stage.minY), preset.rawValue)
            XCTAssertEqual(preview.frame.size, layout.body.size, preset.rawValue)
            XCTAssertEqual([frame("stage.title") != nil, frame("stage.lights") != nil, frame("stage.edge") != nil],
                           [layout.header.height > 0, preset == .floatingPanel, preset != .fit], preset.rawValue)
        }
    }

    func testDotsColoursPresetsAndZoom() {
        let light = Dictionary(uniqueKeysWithValues: stage.values(dark: false)), dark = Dictionary(uniqueKeysWithValues: stage.values(dark: true))
        XCTAssertEqual(light["dots"]?.asString?.components(separatedBy: "M").count, 36 * 36 + 1)
        XCTAssertNotEqual(light["look"], dark["look"])
        stage.zoom = 9
        stage.previewWidth = 480
        XCTAssertEqual("\(stage.zoom) \(stage.preset)", "2.0 panel480")
        stage.previewWidth = nil
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: stage.values(dark: false))["dots"], "")
    }

    func testOnlyInspectingOrOptionTakesThePointerAndAClickPicksThePointOfThePreview() throws {
        XCTAssertNil(frame("stage.pick"))
        stage.optionHeld = true
        show()
        XCTAssertNotNil(frame("stage.pick"))
        (stage.optionHeld, stage.inspecting) = (false, true)
        for zoom: CGFloat in [1, 0.5, 2] {
            stage.zoom = zoom
            show()
            let inside = CGPoint(x: 40 / zoom, y: 30 / zoom)
#if LOOM_PORTABLE
            outcomes = []
            let box = try XCTUnwrap(frame("stage.pick"))
            XCTAssertTrue(view.click(at: CGPoint(x: box.minX + 40, y: box.minY + 30)))
            XCTAssertEqual(outcomes, [.pick(inside)], "\(zoom)")
#endif
            XCTAssertEqual(stage.handle("hover", [40, 30]), .hover(inside), "\(zoom)")
        }
        XCTAssertEqual([stage.handle("leave", []), stage.handle("hover", [-1, 5]), stage.handle("pick", [-1, 5])], [.hover(nil), .hover(nil), PreviewStageState.Outcome.none])
    }

    func testTheNoteStandsByItsTargetAndTheMeasureInTheCorner() throws {
        (stage.note, stage.performance) = (.init(label: "Text", target: CGRect(x: 20, y: 100, width: 40, height: 16)), "16.7 ms")
        show()
        XCTAssertEqual(stage.note?.text, "Text · 40 × 16")
        let layout = stage.layout, note = try XCTUnwrap(frame("stage.note")), measure = try XCTUnwrap(frame("stage.measure"))
        XCTAssertEqual([note.minX, note.maxY], [layout.stage.minX + 20, layout.stage.minY + layout.body.minY + 100 - 6])
        XCTAssertEqual([measure.maxX, measure.minY, measure.height], [stage.size.width - 10, 8, 22])
        stage.zoom = 2
        show()
        XCTAssertEqual(try XCTUnwrap(frame("stage.note")).minX, stage.layout.stage.minX + 40)
        XCTAssertEqual(try XCTUnwrap(frame("stage.note")).maxY, stage.layout.stage.minY + stage.layout.body.minY + 200 - 6)
        (stage.note, stage.performance) = (nil, nil)
        show()
        XCTAssertEqual([frame("stage.note"), frame("stage.measure")], [nil, nil])
    }
}

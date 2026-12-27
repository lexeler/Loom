import AppKit
import LoomCompiler
import LoomCore
@testable import LoomTools
import LoomUI
import XCTest

final class EditorPreviewZoomTests: XCTestCase {
    func testClickHitsTheDisplayedButtonAtEachZoom() throws {
        let fixture = try makePreview()
        defer { fixture.window.close() }
        for zoom: CGFloat in [1.0, 0.5, 1.15, 2.0] {
            fixture.canvas.stage.zoom = zoom
            fixture.canvas.layoutSubtreeIfNeeded()
            XCTAssertNil(fixture.view.superview?.layer?.mask, "the clip belongs outside the zoomed space")
            fixture.view.runtime.set("presses", .int(0))
            fixture.view.updateNow()
            let frame = try rightButtonFrame(in: fixture.view)
            XCTAssertEqual(frame.width, 128, accuracy: 5, "the tree and the inspector label show points of the preview")
            let logical = CGPoint(x: frame.midX, y: frame.midY)
            let displayed = try displayedPoint(logical, at: zoom, in: fixture.view)
            CATransaction.flush()
            let previewLayer = try XCTUnwrap(fixture.view.layer)
            let canvasLayer = try XCTUnwrap(fixture.canvas.layer)
            let projected = previewLayer.convert(frame, to: canvasLayer)
            let visualPoint = fixture.canvas.convert(displayed, from: nil)
            XCTAssertEqual(projected.midX, visualPoint.x, accuracy: 0.01, "zoom \(zoom)")
            XCTAssertEqual(projected.midY, visualPoint.y, accuracy: 0.01, "zoom \(zoom)")
            XCTAssertEqual(projected.width, frame.width * zoom, accuracy: 0.01, "zoom \(zoom)")
            XCTAssertEqual(projected.height, frame.height * zoom, accuracy: 0.01, "zoom \(zoom)")
            let converted = fixture.view.convert(displayed, from: nil)
            XCTAssertEqual(converted.x, logical.x, accuracy: 0.01, "zoom \(zoom)")
            XCTAssertEqual(converted.y, logical.y, accuracy: 0.01, "zoom \(zoom)")

            let hit = fixture.canvas.hitTest(fixture.parent.convert(displayed, from: nil))
            XCTAssertTrue(hit === fixture.view, "zoom \(zoom)")
            if hit === fixture.view {
                fixture.view.mouseDown(with: try mouse(.leftMouseDown, at: displayed, in: fixture.window))
                fixture.view.mouseUp(with: try mouse(.leftMouseUp, at: displayed, in: fixture.window))
            }
            XCTAssertEqual(fixture.view.runtime.value(of: "presses"), .int(1), "zoom \(zoom)")
        }
    }

    func testInspectionOverlayReachesTheDisplayedFarEdge() throws {
        let fixture = try makePreview()
        defer { fixture.window.close() }
        fixture.canvas.stage.inspecting = true
        fixture.canvas.stage.zoom = 2
        fixture.canvas.layoutSubtreeIfNeeded()
        fixture.view.updateNow()
        let frame = try rightButtonFrame(in: fixture.view)
        let logical = CGPoint(x: frame.midX, y: frame.midY)
        let displayed = try displayedPoint(logical, at: 2, in: fixture.view)
        var picked: CGPoint?
        fixture.canvas.onPick = { picked = $0 }
        XCTAssertEqual(fixture.canvas.previewPoint(fromWindowPoint: displayed)?.x ?? -1, logical.x, accuracy: 0.01)

        let hit = try XCTUnwrap(fixture.canvas.hitTest(fixture.parent.convert(displayed, from: nil)))
        XCTAssertTrue(hit === fixture.canvas.host.loomView)
        hit.mouseDown(with: try mouse(.leftMouseDown, at: displayed, in: fixture.window))
        hit.mouseUp(with: try mouse(.leftMouseUp, at: displayed, in: fixture.window))
        let actual = try XCTUnwrap(picked)
        XCTAssertEqual(actual.x, logical.x, accuracy: 0.01)
        XCTAssertEqual(actual.y, logical.y, accuracy: 0.01)
        let projected = fixture.canvas.windowRect(fromPreviewRect: frame)
        XCTAssertEqual(projected.midX, displayed.x, accuracy: 0.01)
        XCTAssertEqual(projected.midY, displayed.y, accuracy: 0.01)
    }

    private func makePreview() throws -> (canvas: PreviewCanvas, view: LoomView, parent: NSView, window: NSWindow) {
        _ = NSApplication.shared
        let frame = NSRect(x: 0, y: 0, width: 900, height: 600)
        let window = makeWindow(frame: frame)
        let parent = NSView(frame: frame)
        window.contentView = parent
        let canvas = PreviewCanvas(frame: frame)
        canvas.stage.preset = .widgetCompact
        parent.addSubview(canvas)
        let document = try LoomCompiler.compile("""
        state presses = 0
        HStack(spacing: 0) {
            Button("Left") { presses += 10 }.frame(width: 128, height: 100).id("left")
            Button("Right") { presses += 1 }.frame(width: 128, height: 100).id("right")
        }
        """)
        let view = LoomView(document: document)
        canvas.preview = view
        canvas.layoutSubtreeIfNeeded()
        view.updateNow()
        return (canvas, view, parent, window)
    }

    private func rightButtonFrame(in view: LoomView) throws -> CGRect {
        let button = try XCTUnwrap(view.element(id: "right"))
        let frame = view.renderedFrame(button)
        XCTAssertGreaterThan(frame.midX, view.bounds.width / 2)
        return frame
    }

    private func displayedPoint(_ point: CGPoint, at zoom: CGFloat, in view: LoomView) throws -> CGPoint {
        let host = try XCTUnwrap(view.superview)
        let stage = try XCTUnwrap(host.superview)
        return stage.convert(CGPoint(x: host.frame.minX + point.x * zoom, y: host.frame.minY + point.y * zoom), to: nil)
    }

    private func mouse(_ type: NSEvent.EventType, at point: CGPoint, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                         clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
    }
}

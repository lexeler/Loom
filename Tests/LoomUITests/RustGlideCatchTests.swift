#if DEBUG && os(macOS)
import AppKit
import LoomCore
@_spi(LoomBench) @testable import LoomUI
import XCTest

final class RustGlideCatchTests: XCTestCase {
    private func withList(in engine: EventEngine, _ body: (EventStage, LoomView, Element) throws -> Void) throws {
        try EventStage.open(.list((0 ..< 900).map { $0 % 40 < 20 ? 30 + $0 % 7 * 5 : 160 + $0 % 11 * 20 }), in: engine) { stage in
            let scroll = try stage.element(.scroll)
            stage.view.scroll(scroll, toOffset: scroll.maxScrollOffset * 0.6, animated: false)
            stage.show()
            try stage.checkEngine()
            try body(stage, stage.view, scroll)
        }
    }

    private func step(_ stage: EventStage) {
        stage.clock += EventStage.frame
        stage.view.stepGlideReplay(EventStage.frame)
        stage.show()
    }

    func testCatchingAGlideKeepsTheRowsWhereACorrectionPutThem() throws {
        try withList(in: .rust) { stage, view, scroll in
            var corrections = 0
            for _ in 0 ..< 60 where corrections < 5 {
                XCTAssertTrue(view.layerScrollMotion.startPhysicsGlide(scroll, velocity: -3000))
                for _ in 0 ..< 40 {
                    step(stage)
                    let glide = view.layerScrollMotion.glide
                    guard glide.owned else { break }
                    guard abs(scroll.scrollOffset.y - glide.lastModel) > 2 else { continue }
                    XCTAssertNil((scroll.renderObject as? ScrollLayer)?.glideTrack)
                    let before = scroll.scrollOffset.y, row = try XCTUnwrap(view.rustPage?.firstVisibleRow())
                    view.layerScrollMotion.stopGlide(touching: true, reason: "test")
                    stage.show()
                    XCTAssertEqual(scroll.scrollOffset.y, before, accuracy: 0.01)
                    let after = try XCTUnwrap(view.rustPage?.firstVisibleRow())
                    XCTAssertEqual(after.index, row.index)
                    XCTAssertEqual(after.place, row.place, accuracy: 0.01)
                    corrections += 1
                    break
                }
            }
            XCTAssertGreaterThan(corrections, 0)
        }
    }

    func testCatchingAGlideOnItsOwnLayerStillAddsTheCorrection() throws {
        try withList(in: .swift) { stage, view, scroll in
            XCTAssertTrue(view.layerScrollMotion.startPhysicsGlide(scroll, velocity: 3000))
            for _ in 0 ..< 5 { step(stage) }
            let layer = try XCTUnwrap(scroll.renderObject as? ScrollLayer), track = try XCTUnwrap(layer.glideTrack)
            stage.clock += 1.0 / 120
            let shown = track.offset(at: layer.content.convertTime(stage.clock, from: nil))
            let shift = scroll.scrollOffset.y - view.layerScrollMotion.glide.lastModel
            scroll.scrollOffset.y += 50
            view.layerScrollMotion.stopGlide(touching: true, reason: "test")
            XCTAssertEqual(scroll.scrollOffset.y, shown + shift + 50, accuracy: 0.01)
        }
    }
}
#endif

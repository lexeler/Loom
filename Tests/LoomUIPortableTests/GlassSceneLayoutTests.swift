import Foundation
import LoomCore
@testable import LoomUI
import XCTest

final class GlassSceneLayoutTests: XCTestCase {
    private let size = CGSize(width: 520, height: 340)

    func testModeKeepsOnlyTheActiveSurfaceAndSkipsUnusedBackends() {
        func unexpected() -> Bool { XCTFail("Unneeded backend lookup"); return true }
        func cleanup(_ mode: GlassSurfaceMode) -> [GlassSurfaceMode.Cleanup] {
            var removed: [GlassSurfaceMode.Cleanup] = []
            mode.clearUnused { removed.append($0) }
            return removed
        }
        XCTAssertEqual(cleanup(.init(glass: false, baked: unexpected(), metal: unexpected(), hosted: unexpected())), [.baked, .metal, .legacy, .hosted])
        XCTAssertEqual(cleanup(.init(glass: true, baked: true, metal: unexpected(), hosted: unexpected())), [.metal, .legacy, .hosted, .tracking])
        XCTAssertEqual(cleanup(.init(glass: true, baked: false, metal: true, hosted: unexpected())), [.baked, .tracking, .legacy, .hosted])
        XCTAssertEqual(cleanup(.init(glass: true, baked: false, metal: false, hosted: true)), [.baked, .metal, .legacy])
        XCTAssertEqual(cleanup(.init(glass: true, baked: false, metal: false, hosted: false)), [.baked, .metal, .hosted])
    }

    func testSinglePressedLensMapsTheCaptureIntoLayerBounds() throws {
        var look = MetalGlassLook()
        look.contentLensing = true
        let frame = CGRect(x: 120, y: 80, width: 96, height: 48)
        var layout = GlassSceneLayout(look: look, spacing: -1, single: true)
        layout.add(frame, radius: 50)
        let plan = try XCTUnwrap(layout.plan(size: size, scale: 2, gamma: 2.4, pressScale: 0.75, members: 0))
        var expected = look.recipe(smoothness: 8).scene(canvas: [520, 340], scale: 2, elements: [([120, 80, 96, 48], 24)], layerScale: 0.75)
        expected.foreground = .contentLensing
        expected.renderOptions.targetGamma = 2.4
        XCTAssertEqual(plan.core.root, expected)
        XCTAssertNil(plan.group)
        let lens = plan.core.lens(frame: frame, bounds: CGRect(x: 6, y: 3, width: 48, height: 96))
        XCTAssertEqual(lens.rect.size, CGSize(width: 128, height: 96))
        XCTAssertEqual(lens.local, CGPoint(x: 0.25, y: -20))
        XCTAssertEqual(lens.frame.minX, 120 - CGFloat(plan.core.canvas[0]))
        XCTAssertEqual(lens.frame.minY, 80 - CGFloat(plan.core.canvas[1]))
    }

    func testAZoomedSceneKeepsItsRecipeAndTheScaleOfTheDisplayChoosesIt() throws {
        for scale in [1.0, 2, 3] {
            var layout = GlassSceneLayout(look: MetalGlassLook(), spacing: 8, single: true)
            layout.add(CGRect(x: 120, y: 80, width: 160, height: 90), radius: 22)
            let rest = try XCTUnwrap(layout.plan(size: size, scale: scale, gamma: 2.2, pressScale: 1, members: 0)).core
            for zoom in [0.5, 1.25, 2] {
                let zoomed = try XCTUnwrap(layout.plan(size: size, scale: scale, gamma: 2.2, zoom: zoom, pressScale: 1, members: 0)).core
                var expected = rest.root
                expected.scale = scale * zoom
                XCTAssertEqual(zoomed.root, expected)
                XCTAssertEqual(zoomed.rootPixels, [Int(520 * scale * zoom), Int(340 * scale * zoom)])
                XCTAssertEqual(Double(zoomed.width), Double(rest.width) * zoom, accuracy: 3)
                XCTAssertEqual(zoomed.pyramid.radiusL0, rest.pyramid.radiusL0 * zoom, accuracy: 1e-9)
            }
        }
    }

    func testATabBarRepeatsTheEdgeOfTheScreenAndOtherGlassMirrorsIt() throws {
        var layout = GlassSceneLayout(look: MetalGlassLook(), spacing: 8, single: true)
        layout.add(CGRect(x: 120, y: 80, width: 160, height: 90), radius: 22)
        let glass = try XCTUnwrap(layout.plan(size: size, scale: 2, gamma: 2.2, pressScale: 1, members: 0)).core
        let bar = try XCTUnwrap(layout.plan(size: size, scale: 2, gamma: 2.2, pressScale: 1, members: 0, tabBar: true)).core
        XCTAssertEqual(glass.root.renderOptions.pyramidEdgeMode, 2)
        XCTAssertEqual(bar.root.renderOptions.pyramidEdgeMode, 1)
        XCTAssertLessThan(bar.pyramid.capSize[0], glass.pyramid.capSize[0])
    }

    func testGroupUsesTheSmallestMemberForRefractionAndTheUnionForTheField() throws {
        var look = MetalGlassLook()
        look.dark = true
        look.contentLensing = true
        let first = CGRect(x: 100, y: 110, width: 80, height: 40)
        let second = CGRect(x: 210, y: 120, width: 110, height: 80)
        var layout = GlassSceneLayout(look: look, spacing: 48, single: false)
        layout.add(first)
        layout.add(second)
        let plan = try XCTUnwrap(layout.plan(size: size, scale: 2, gamma: 2.2, pressScale: 0.8, members: 2))
        XCTAssertEqual(plan.core.root.elements.map(\.frame), [[100, 110, 220, 90]])
        XCTAssertEqual(plan.core.root.inputs.numbers["InnerRefractionAmount"], -20)
        XCTAssertEqual(plan.core.root.inputs.numbers["InnerRefractionHeight"], 10)
        XCTAssertNil(plan.core.root.foreground)
        let group = try XCTUnwrap(plan.group)
        XCTAssertEqual(group.clamp, 52)
        XCTAssertEqual(group.rects, [[52, 62, 176, 136], [162, 72, 206, 176]])
        XCTAssertEqual(group.rect, [52, 62, 316, 186])
        let rounded = plan.core.roundedMember(GlassSceneLayout.rounded(second, radius: 72))
        XCTAssertEqual(rounded.frame, [210 - plan.core.canvas[0], 120 - plan.core.canvas[1], 110, 80])
        XCTAssertEqual(rounded.cornerRadius, 40)
        XCTAssertEqual(rounded.gradientOvalization, plan.core.root.elements[0].gradientOvalization)
    }

    func testGroupValidationIncludesRoundedBoxesAndStopsAtTheFirstRejectedPath() {
        let layout = GlassSceneLayout(look: MetalGlassLook(), spacing: 0, single: false)
        let path = CGRect(x: 50, y: 50, width: 20, height: 20)
        let rounded = CGRect(x: 195, y: 215, width: 15, height: 15)
        var checked: [Int] = []
        XCTAssertFalse(layout.buildableGroup([path, rounded], paths: [(1, path), (2, path)]) { id, rect in
            checked.append(id)
            XCTAssertEqual(rect, CGRect(x: 12, y: 12, width: 96, height: 96))
            return false
        })
        XCTAssertEqual(checked, [1])
    }

    func testIncompleteGroupRetainsEachFrameAndItsFallbackRadius() throws {
        var layout = GlassSceneLayout(look: MetalGlassLook(), spacing: 16, single: false)
        layout.add(CGRect(x: 10, y: 10, width: 25, height: 32))
        layout.add(CGRect(x: 60, y: 10, width: 80, height: 40), radius: 14)
        let plan = try XCTUnwrap(layout.plan(size: size, scale: 2, gamma: 2.2, pressScale: 1, members: 1))
        XCTAssertNil(plan.group)
        XCTAssertEqual(plan.core.root.elements.map(\.cornerRadius), [0, 14])
        XCTAssertEqual(plan.core.root.elements.map(\.frame), [[10, 10, 25, 32], [60, 10, 80, 40]])
    }

    func testFieldLimitsAreInPixelsAndDoNotDiscardTheScene() throws {
        for extra in [0, 1] {
            var layout = GlassSceneLayout(look: MetalGlassLook(), spacing: 48, single: false)
            layout.add(CGRect(x: 100, y: 70, width: 50, height: 40))
            layout.add(CGRect(x: 4050 + extra, y: 70, width: 50, height: 40))
            let plan = try XCTUnwrap(layout.plan(size: CGSize(width: 5000, height: 240), scale: 1, gamma: 2.2, pressScale: 1, members: 2))
            XCTAssertEqual(plan.group != nil, extra == 0)
            XCTAssertEqual(plan.core.root.elements.count, 1)
        }
        for side in [1.0, 1.5, 2048, 2048.5] {
            XCTAssertEqual(GlassSceneLayout.singleField(CGRect(x: 0, y: 0, width: side, height: 2), scale: 2), side > 1 && side <= 2048)
        }
    }

    func testEmptyAndOutOfBoundsFramesCannotProduceACapture() {
        var layout = GlassSceneLayout(look: MetalGlassLook(), spacing: -1, single: true)
        XCTAssertFalse(GlassSceneLayout.usable(.zero))
        XCTAssertFalse(GlassSceneLayout.usable(CGRect(x: 1_000_000, y: 0, width: 1, height: 1)))
        XCTAssertNil(layout.plan(size: size, scale: 2, gamma: 2.2, pressScale: 1, members: 0))
        layout.add(CGRect(x: -400, y: 80, width: 10, height: 10))
        XCTAssertNil(layout.plan(size: size, scale: 2, gamma: 2.2, pressScale: 1, members: 0))
        XCTAssertNil(layout.plan(size: .zero, scale: 2, gamma: 2.2, pressScale: 1, members: 0))
    }
}

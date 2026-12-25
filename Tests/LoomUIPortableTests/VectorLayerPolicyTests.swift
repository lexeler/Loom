import LoomCompiler
import LoomCore
@testable import LoomUI
import XCTest

final class VectorLayerPolicyTests: XCTestCase {
    private func shape(fill: VectorPaint = .color(0xff), stroke: VectorPaint = .none, clip: Int32 = -1) -> VectorNode {
        var n = VectorNode()
        n.fill = fill
        n.stroke = stroke
        n.clip = clip
        return n
    }

    private func group(opacity: Float = 1, clip: Int32 = -1) -> VectorNode {
        var n = VectorNode()
        n.group = true
        n.opacity = opacity
        n.clip = clip
        return n
    }

    private func policy(_ nodes: [VectorNode], gradients: [VectorGradient] = [], clips: [VectorClip] = []) -> VectorLayerPolicy {
        var content = VectorContent()
        content.nodes = nodes
        content.gradients = gradients
        content.clips = clips
        return VectorLayerPolicy(content)
    }

    private func style(_ modifiers: String = "") throws -> ElementStyle {
        try LoomRuntime(document: LoomCompiler.compile("Svg(\"\"\"<svg viewBox=\"0 0 4 4\"></svg>\"\"\")\(modifiers)")).root.style
    }

    func testTheCostCountsTheLayersADrawingNeeds() {
        XCTAssertEqual(policy([]).cost, 0)
        XCTAssertEqual(policy([shape()]).cost, 1)
        XCTAssertEqual(policy([shape(stroke: .current)]).cost, 2)
        XCTAssertEqual(policy([shape(fill: .none)]).cost, 0)
        XCTAssertEqual(policy([shape(fill: .gradient(0), stroke: .gradient(0))]).cost, 6)
        XCTAssertEqual(policy([shape(clip: 0)]).cost, 3)
        XCTAssertEqual(policy([group()]).cost, 0)
        XCTAssertEqual(policy([group(opacity: 0.5)]).cost, 1)
        XCTAssertEqual(policy([group(clip: 0)]).cost, 2)
        XCTAssertEqual(policy([group(opacity: 0.5, clip: 0), shape(), shape(stroke: .color(0xff))]).cost, 5)
        XCTAssertTrue(policy([shape(), shape(stroke: .gradient(0))]).gradientPaint)
        XCTAssertFalse(policy([group(), shape(stroke: .current)]).gradientPaint)
    }

    func testLayersCannotShowEveryClipAndGradient() {
        var clip = VectorClip()
        XCTAssertTrue(policy([], clips: [clip]).layerable)
        clip.userSpace = false
        XCTAssertFalse(policy([], clips: [VectorClip(), clip]).layerable)
        var line = VectorGradient()
        line.coords = [0, 0, 5, 5]
        XCTAssertTrue(policy([], gradients: [line]).layerable)
        for spread: UInt8 in [1, 2] {
            line.spread = spread
            XCTAssertFalse(policy([], gradients: [line]).layerable)
        }
        func ring(_ focus: [Float]) -> Bool {
            var g = VectorGradient()
            g.radial = true
            g.coords = [5, 6, 3] + focus
            return policy([], gradients: [g]).layerable
        }
        XCTAssertTrue(ring([5, 6, 0]))
        XCTAssertFalse(ring([4, 6, 0]))
        XCTAssertFalse(ring([5, 5, 0]))
        XCTAssertFalse(ring([5, 6, 1]))
    }

    func testADrawingWithABlurOrAShadowStaysABitmap() throws {
        var effect = VectorEffect(), content = VectorContent(), blurred = group()
        effect.blur = 2
        blurred.effect = 0
        blurred.end = 2
        content.nodes = [blurred, shape()]
        content.effects = [effect]
        let fixed = VectorLayerPolicy(content)
        XCTAssertFalse(fixed.layerable)
        for modifier in ["", ".rasterize(false)", ".stroke(0.5)"] {
            XCTAssertFalse(fixed.usesLayers(try style(modifier)), modifier)
        }
    }

    func testSmallDrawingsWithoutGradientsAreLayers() throws {
        let plain = try style()
        XCTAssertTrue(policy([shape()]).usesLayers(plain))
        XCTAssertTrue(policy(Array(repeating: shape(), count: 24)).usesLayers(plain))
        XCTAssertFalse(policy(Array(repeating: shape(), count: 25)).usesLayers(plain))
        XCTAssertFalse(policy([shape(fill: .gradient(0))]).usesLayers(plain))
    }

    func testRasterizeDecidesBeforeTheCost() throws {
        let small = policy([shape()]), large = policy(Array(repeating: shape(fill: .gradient(0)), count: 25))
        XCTAssertFalse(small.usesLayers(try style(".rasterize(true)")))
        XCTAssertFalse(small.usesLayers(try style(".rasterize(true).lineCap(\"round\")")))
        XCTAssertTrue(large.usesLayers(try style(".rasterize(false)")))
    }

    func testStrokesThatChangeNeedLayers() throws {
        let large = policy(Array(repeating: shape(fill: .gradient(0)), count: 25))
        for modifier in [".stroke(0.5)", ".dash([2, 1])", ".lineCap(\"round\")", ".lineJoin(\"bevel\")"] {
            XCTAssertTrue(large.usesLayers(try style(modifier)), modifier)
        }
    }

    func testADrawingThatLayersCannotShowStaysABitmap() throws {
        var clip = VectorClip()
        clip.userSpace = false
        let fixed = policy([shape()], clips: [clip])
        for modifier in ["", ".rasterize(false)", ".stroke(0.5)"] {
            XCTAssertFalse(fixed.usesLayers(try style(modifier)), modifier)
        }
    }

    func testOnlyTheLookOfAStrokeRebuildsItsLayers() throws {
        XCTAssertEqual(VectorLayerPolicy.strokeStyle(try style()), "")
        let quarter = VectorLayerPolicy.strokeStyle(try style(".stroke(0.25)"))
        XCTAssertNotEqual(quarter, "")
        XCTAssertEqual(quarter, VectorLayerPolicy.strokeStyle(try style(".stroke(0.75)")))
        let looks = try ["", ".lineCap(\"round\")", ".lineCap(\"square\")", ".lineJoin(\"round\")", ".dash([2, 1])", ".dash([2, 3])"].map { VectorLayerPolicy.strokeStyle(try style(".stroke(0.25)" + $0)) }
        XCTAssertEqual(Set(looks).count, looks.count)
    }

    func testLayersAreRebuiltOnlyWhenTheyShowSomethingElse() {
        var drawn = VectorDrawnState<Int>()
        XCTAssertTrue(drawn.rebuildsLayers(for: 7, strokeStyle: "", shown: true, resized: false))
        drawn.showLayers(for: 7, strokeStyle: "round")
        XCTAssertFalse(drawn.rebuildsLayers(for: 7, strokeStyle: "round", shown: true, resized: false))
        XCTAssertTrue(drawn.rebuildsLayers(for: 7, strokeStyle: "round", shown: true, resized: true))
        XCTAssertTrue(drawn.rebuildsLayers(for: 8, strokeStyle: "round", shown: true, resized: false))
        XCTAssertTrue(drawn.rebuildsLayers(for: 7, strokeStyle: "square", shown: true, resized: false))
        XCTAssertTrue(drawn.rebuildsLayers(for: 7, strokeStyle: "round", shown: false, resized: false))
    }

    func testABitmapIsDrawnAgainForAnotherKeyOrWhenItIsGone() {
        var drawn = VectorDrawnState<Int>()
        XCTAssertTrue(drawn.redrawsBitmap(for: 7, shown: false))
        drawn.showBitmap(for: 7)
        XCTAssertFalse(drawn.redrawsBitmap(for: 7, shown: true))
        XCTAssertTrue(drawn.redrawsBitmap(for: 8, shown: true))
        XCTAssertTrue(drawn.redrawsBitmap(for: 7, shown: false))
        drawn.showLayers(for: 8, strokeStyle: "")
        XCTAssertFalse(drawn.redrawsBitmap(for: 8, shown: true))
        XCTAssertTrue(drawn.redrawsBitmap(for: 7, shown: true))
    }
}

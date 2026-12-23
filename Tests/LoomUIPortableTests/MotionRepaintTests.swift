import LoomCompiler
import LoomCore
import LoomGeometry
@testable import LoomUI
import XCTest

final class MotionRepaintTests: XCTestCase {
    private var runtime: LoomRuntime!

    private func view(_ source: String) throws -> Element {
        runtime = LoomRuntime(document: try LoomCompiler.compile("state on = false\nZStack { \(source) }"), trust: .app)
        _ = runtime.flush()
        let view = try XCTUnwrap(runtime.root.children.first)
        view.rendered = true
        view.dirty = []
        return view
    }

    private func change(_ source: String) throws -> Element {
        let view = try view(source)
        runtime.set("on", true)
        _ = runtime.flush()
        return view
    }

    private func repaint(_ e: Element, _ layer: LoomMotionRepaint.Layer = .plain, shaded: Bool = false, surfaced: Bool = false,
                         turned: Bool = false, turnsCube: Bool = false, inCube: Bool = false) -> LoomMotionRepaint {
        LoomMotionRepaint(e, layer: layer, shaded: shaded, surfaced: surfaced, turned: turned, turnsCube: turnsCube, inCube: inCube)
    }

    private func dirty(_ e: Element, _ bits: Dirty) -> Element {
        e.dirty = bits
        return e
    }

    private func alone(_ e: Element, shaded: Bool = false, surfaced: Bool = false, recolors: Bool = true, carries: Bool = true) -> Bool {
        LoomMotionRepaint.standsAlone(e, shaded: shaded, surfaced: surfaced, recolors: recolors, carriesChildren: carries)
    }

    func testAPlainViewDrawsOnlyWhatChanged() throws {
        let fade = try change("Rect().opacity(on ? 1 : 0.5)")
        XCTAssertEqual(fade.dirty, .opacity)
        XCTAssertEqual(repaint(fade).route, .plain)
        XCTAssertEqual(repaint(fade).steps, .opacity)
        let move = try change("Rect().offset(x: on ? 10 : 0)")
        XCTAssertEqual(repaint(move).steps, .transform)
        let both = try change("Rect().opacity(on ? 1 : 0.5).scale(on ? 1 : 2)")
        XCTAssertEqual(repaint(both).steps, [.opacity, .transform])
        let fill = try change("Rect().background(on ? \"#ff0000\" : \"#00ff00\").opacity(on ? 1 : 0.5)")
        XCTAssertEqual(repaint(fill).steps, [.background, .opacity])
        XCTAssertEqual(repaint(dirty(fill, [])).steps, [])
    }

    func testAShaderOnlyGetsNewInputsWhenItWasPainted() throws {
        let view = try view("Rect()")
        XCTAssertEqual(repaint(dirty(view, .paint), shaded: true).route, .uniforms)
        XCTAssertEqual(repaint(dirty(view, .paint), shaded: true).steps, [])
        XCTAssertEqual(repaint(dirty(view, [.paint, .opacity, .transform]), .linearBar, shaded: true, surfaced: true, turnsCube: true, inCube: true).route, .uniforms)
        XCTAssertEqual(repaint(dirty(view, [.paint, .opacity, .transform]), shaded: true, turnsCube: true, inCube: true).steps, [.opacity, .transform])
        XCTAssertEqual(repaint(dirty(view, [.opacity, .transform]), shaded: true).route, .full)
        XCTAssertEqual(repaint(dirty(view, [.opacity, .transform]), shaded: true).steps, [])
    }

    func testSurfacesAndOtherLayersArePaintedInFull() throws {
        let view = try view("Rect()")
        for layer in [LoomMotionRepaint.Layer.plain, .linearBar, .checkbox, .special] {
            XCTAssertEqual(repaint(dirty(view, .transform), layer, surfaced: true).route, .full)
        }
        XCTAssertEqual(repaint(dirty(view, .transform), .special).route, .full)
        XCTAssertEqual(repaint(dirty(view, [.paint, .opacity, .transform]), .special).steps, .background)
        let glass = try change("Rect().blend(\"screen\").opacity(on ? 1 : 0.5)")
        XCTAssertTrue(glass.style.hasSurface)
        XCTAssertEqual(repaint(glass).route, .full)
        XCTAssertEqual(repaint(glass, .checkbox).route, .control)
    }

    func testAControlMovesItsLayerOnlyWhenItLeavesOrLeftItsPlace() throws {
        let slider = try change("Slider(on ? 0.7 : 0.1, min: 0, max: 1, lineWidth: 4).linear([:])")
        XCTAssertEqual(slider.dirty, .transform)
        for layer in [LoomMotionRepaint.Layer.linearBar, .checkbox] {
            XCTAssertEqual(repaint(slider, layer).route, .control)
            XCTAssertEqual(repaint(slider, layer).steps, .value)
            XCTAssertEqual(repaint(slider, layer, turned: true).steps, [.value, .transform])
            XCTAssertEqual(repaint(slider, layer, turnsCube: true, inCube: true).steps, .value)
        }
        for placed in [".scale(1.5)", ".rotation(20)", ".offset(x: 4)", ".offset(y: 4)"] {
            let moved = try change("Slider(on ? 0.7 : 0.1, min: 0, max: 1, lineWidth: 4).linear([:])\(placed)")
            XCTAssertEqual(repaint(moved, .linearBar).steps, [.value, .transform], placed)
        }
        let fade = try change("Slider(0.1, min: 0, max: 1, lineWidth: 4).linear([:]).opacity(on ? 1 : 0.5).offset(x: 4)")
        XCTAssertEqual(repaint(fade, .linearBar, turned: true).steps, .opacity)
    }

    func testTheRangeOfAChartIsDrawnBeforeTheChartItself() throws {
        for kind in ["Chart", "ChartPreview"] {
            let chart = try change("\(kind)(type: .line, series: [[\"id\": \"a\", \"color\": \"#34C759\", \"values\": [1, 2, 3]]], x: [1, 2, 3], range: on ? [0, 0.5] : [0, 1])")
            XCTAssertEqual(chart.dirty, .transform, kind)
            XCTAssertEqual(repaint(chart, .special).route, .plain, kind)
            XCTAssertEqual(repaint(chart, .special).steps, [.chartRange, .transform], kind)
            XCTAssertEqual(repaint(chart, .special, surfaced: true).steps, .chartRange, kind)
            XCTAssertEqual(repaint(dirty(chart, .opacity), .special).steps, .opacity, kind)
        }
    }

    func testCubesTurnWithTheirBoxAndFacesFollowAlways() throws {
        let cube = try change("ZStack { Rect() Rect() }.cube([\"progress\": on ? 0.5 : 0, \"direction\": \"left\"])")
        XCTAssertEqual(cube.dirty, .transform)
        XCTAssertEqual(repaint(cube).steps, [.transform, .cube])
        XCTAssertEqual(repaint(dirty(cube, .opacity), turnsCube: true).steps, .opacity)
        let view = try view("Rect()")
        XCTAssertEqual(repaint(dirty(view, .transform), turnsCube: true).steps, [.transform, .cube])
        XCTAssertEqual(repaint(dirty(view, .opacity), inCube: true).steps, [.opacity, .cubeFace])
        XCTAssertEqual(repaint(dirty(view, []), inCube: true).steps, .cubeFace)
    }

    func testFactsOfTheLayerAreReadOnlyWhenTheyMatter() throws {
        func reads(_ e: Element, _ layer: LoomMotionRepaint.Layer, shaded: Bool = false) -> [String] {
            var reads: [String] = []
            func read(_ name: String) -> Bool { reads.append(name); return false }
            _ = LoomMotionRepaint(e, layer: layer, shaded: shaded, surfaced: false, turned: read("turned"), turnsCube: read("turnsCube"), inCube: read("inCube"))
            return reads
        }
        let still = try view("Rect()")
        XCTAssertEqual(reads(dirty(still, .opacity), .plain), ["inCube"])
        XCTAssertEqual(reads(dirty(still, .transform), .plain), ["turnsCube", "inCube"])
        XCTAssertEqual(reads(dirty(still, .opacity), .checkbox), [])
        XCTAssertEqual(reads(dirty(still, .transform), .checkbox), ["turned"])
        XCTAssertEqual(reads(dirty(still, .paint), .plain, shaded: true), [])
        XCTAssertEqual(reads(dirty(still, .transform), .special), [])
        XCTAssertEqual(reads(dirty(try view("Rect().scale(2)"), .transform), .checkbox), [])
    }

    func testAViewStandsAloneWhenOnlyItsPoseOrFillChanged() throws {
        let view = try view("Rect()")
        XCTAssertTrue(alone(dirty(view, .opacity)))
        XCTAssertTrue(alone(dirty(view, .transform)))
        for bits: Dirty in [[], .layout, [.transform, .moved], [.opacity, .children], .created] { XCTAssertFalse(alone(dirty(view, bits))) }
        view.dirty = .opacity
        view.rendered = false
        XCTAssertFalse(alone(view))
        let fill = try change("Rect().background(on ? \"#ff0000\" : \"#00ff00\")")
        XCTAssertTrue(alone(fill))
        XCTAssertFalse(alone(fill, recolors: false))
        XCTAssertFalse(alone(try change("Rect().borderWidth(on ? 1 : 2)")))
        for kind in ["TextField(\"a\")", "Particles(count: 3)"] { XCTAssertFalse(alone(dirty(try self.view(kind), .opacity)), kind) }
    }

    func testARingStandsAloneWhenOnlyItsProgressChanged() throws {
        let ring = try change("RadialProgress(\"fetching\", progress: on ? 0.7 : 0.1).frame(width: 40, height: 40)")
        XCTAssertEqual(ring.dirty, .paint)
        XCTAssertTrue(alone(ring, recolors: false))
        XCTAssertEqual(repaint(ring, .special).route, .full)
        XCTAssertEqual(repaint(ring, .special).steps, [])
        let faded = try change("RadialProgress(\"fetching\", progress: on ? 0.7 : 0.1).opacity(on ? 1 : 0.5)")
        XCTAssertTrue(alone(faded, recolors: false))
        for other in ["RadialProgress(on ? \"play\" : \"fetching\", progress: on ? 0.7 : 0.1)", "RadialProgress(\"fetching\", progress: on ? 0.7 : 0.1).background(on ? \"#ff0000\" : \"#00ff00\")",
                      "RadialProgress(\"fetching\", progress: on ? 0.7 : 0.1).frame(width: on ? 40 : 30)"] {
            XCTAssertFalse(alone(try change(other)), other)
        }
    }

    func testAShadedViewStandsAloneWhenOnlyItsUniformsChanged() throws {
        let view = try view("Rect()")
        view.uniformPaint = true
        XCTAssertTrue(alone(dirty(view, .paint), shaded: true, recolors: false))
        XCTAssertTrue(alone(dirty(view, [.paint, .transform]), shaded: true))
        XCTAssertFalse(alone(dirty(view, .transform), shaded: true))
        XCTAssertFalse(alone(dirty(view, .paint)))
        XCTAssertTrue(alone(dirty(view, .paint), shaded: true, surfaced: true))
        XCTAssertFalse(alone(dirty(view, [.paint, .opacity]), shaded: true, surfaced: true))
        XCTAssertFalse(alone(dirty(view, .opacity), surfaced: true))
        view.uniformPaint = false
        XCTAssertFalse(alone(dirty(view, .paint), shaded: true))
    }

    func testAGroupStandsAloneWhenItCarriesItsChildrenAndIsNotPainted() throws {
        let group = try change("ZStack { Rect() }.background(on ? \"#ff0000\" : \"#00ff00\")")
        XCTAssertTrue(group.backgroundPaint)
        XCTAssertFalse(alone(group))
        XCTAssertTrue(alone(dirty(group, .transform)))
        XCTAssertFalse(alone(dirty(group, .transform), carries: false))
    }

    func testAStyleRunsItsOwnCurve() throws {
        let view = try view("Rect().opacity(on ? 1 : 0).animation(.easeOut(duration: 0.3)).colorAnimation(duration: 0.2)")
        let motion = LoomStyleMotion(view.style, held: false)
        XCTAssertTrue(motion.animates && motion.runs)
        XCTAssertEqual(motion.curve(view.style, limit: 0.1), view.style.animationCurve)
        XCTAssertEqual(motion.duration(view.style), 0.3)
        XCTAssertEqual(motion.recolor, view.style.colorCurve)
        let held = LoomStyleMotion(view.style, held: true)
        XCTAssertFalse(held.animates || held.runs)
        XCTAssertNil(held.recolor)
        XCTAssertNil(held.curve(view.style, limit: 1))
        XCTAssertEqual(held.duration(view.style), 0)
        let tinted = try self.view("Rect().colorAnimation(duration: 0.2)")
        let recolor = LoomStyleMotion(tinted.style, held: false)
        XCTAssertFalse(recolor.animates)
        XCTAssertTrue(recolor.runs)
        XCTAssertNil(recolor.curve(tinted.style, limit: 1))
        XCTAssertEqual(recolor.duration(tinted.style), 0.2)
        let still = try self.view("Rect()")
        XCTAssertFalse(LoomStyleMotion(still.style, held: false).runs)
    }

    func testAStyleWithoutACurveTakesTheDefaultWithinTheLimit() throws {
        let view = try view("Rect().animation(0.3)")
        XCTAssertNil(view.style.animationCurve)
        let motion = LoomStyleMotion(view.style, held: false)
        XCTAssertEqual(motion.curve(view.style, limit: 0.2), LoomCurve(kind: .timing("default"), duration: 0.2, delay: 0))
        XCTAssertEqual(motion.curve(view.style, limit: 1), LoomCurve(kind: .timing("default"), duration: 0.3, delay: 0))
        XCTAssertEqual(motion.duration(view.style), 0.3)
    }

    func testAViewAppearsInPixelStepsOnlyFromNothing() throws {
        let view = try view("Rect().animation(0.3, appear: \"pixelSteps\")")
        let motion = LoomStyleMotion(view.style, held: false)
        XCTAssertTrue(motion.stepsPixels(view.style, from: 0))
        XCTAssertFalse(motion.stepsPixels(view.style, from: 0.5))
        XCTAssertFalse(LoomStyleMotion(view.style, held: true).stepsPixels(view.style, from: 0))
        let hidden = try self.view("Rect().opacity(0).animation(0.3, appear: \"pixelSteps\")")
        XCTAssertFalse(LoomStyleMotion(hidden.style, held: false).stepsPixels(hidden.style, from: 0))
        let plain = try self.view("Rect().animation(0.3)")
        XCTAssertFalse(LoomStyleMotion(plain.style, held: false).stepsPixels(plain.style, from: 0))
    }
}

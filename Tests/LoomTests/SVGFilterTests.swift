import LoomGeometry
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class SVGFilterTests: XCTestCase {
    private func compile(_ body: String, limits: VectorLimits = .app, warnings expected: [String] = []) throws -> VectorContent {
        let (vector, warnings) = try LoomSVG.compile("<svg viewBox='0 0 100 100'>\(body)</svg>", limits: limits)
        XCTAssertEqual(warnings, expected, body)
        XCTAssertEqual(try LoomVector.decode(vector.encoded(), limits: limits), vector)
        XCTAssertNil(vector.content.validate(limits))
        return vector.content
    }

    private func shadow(_ dx: Float, _ dy: Float, _ blur: Float, _ color: UInt32, inner: Bool = false, solid: Bool = false, cutOut: Bool = false) -> VectorShadow {
        var shadow = VectorShadow()
        (shadow.dx, shadow.dy, shadow.blur, shadow.color, shadow.isInner, shadow.isSolid, shadow.isCutOut) = (dx, dy, blur, color, inner, solid, cutOut)
        return shadow
    }

    private func effect(_ steps: String, filter: String = "color-interpolation-filters='sRGB'", warnings: [String] = []) throws -> VectorEffect? {
        try compile("<filter id='f' filterUnits='userSpaceOnUse' x='-50' y='-50' width='200' height='200' \(filter)>\(steps)</filter><rect width='40' height='40' fill='red' filter='url(#f)'/>", warnings: warnings).effects.first
    }

    private let start = "<feFlood flood-opacity='0' result='back'/>"
    private let solid = "<feColorMatrix in='SourceAlpha' type='matrix' values='0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 127 0' result='hard'/>"
    private func dyed(_ alpha: String) -> String { "<feColorMatrix type='matrix' values='0 0 0 0 1 0 0 0 0 0 0 0 0 0 0 0 0 0 \(alpha) 0'/>" }

    func testFigmaEffects() throws {
        let blur = try XCTUnwrap(effect("\(start)<feBlend in='SourceGraphic' in2='back' result='shape'/><feGaussianBlur stdDeviation='2.5'/>"))
        XCTAssertEqual([blur.blur, Float(blur.shadows.count)], [2.5, 0])
        let drop = "\(start)\(solid)<feOffset dx='1' dy='-4'/><feGaussianBlur stdDeviation='2'/><feComposite in2='hard' operator='out'/>\(dyed("0.4"))<feBlend mode='normal' in2='back' result='drop'/>"
        let inner = "\(solid)<feOffset dy='3'/><feGaussianBlur stdDeviation='1.5'/><feComposite in2='hard' operator='arithmetic' k2='-1' k3='1'/>\(dyed("1"))<feBlend mode='normal' in2='shape' result='inner'/>"
        let all = try XCTUnwrap(effect("\(drop)<feBlend in='SourceGraphic' in2='drop' result='shape'/>\(inner)<feGaussianBlur stdDeviation='1'/>"))
        XCTAssertEqual(all.shadows, [shadow(1, -4, 2, 0xff00_0066, solid: true, cutOut: true), shadow(0, 3, 1.5, 0xff00_00ff, inner: true, solid: true)])
        XCTAssertEqual(all.blur, 1)
        XCTAssertTrue(all.drawsSource)
        XCTAssertFalse(all.isLinear)
    }

    func testChainsOfOtherPrograms() throws {
        let merge = "<feMerge><feMergeNode/><feMergeNode in='SourceGraphic'/></feMerge>"
        XCTAssertEqual(try effect("<feOffset in='SourceAlpha' dy='2' result='o'/><feGaussianBlur in='o' stdDeviation='3 3' result='b'/>\(dyed("0.5"))\(merge)")?.shadows, [shadow(0, 2, 3, 0xff00_0080)])
        XCTAssertEqual(try effect("<feFlood flood-color='lime' flood-opacity='.2' result='flood'/><feComposite in='flood' in2='SourceGraphic' operator='in'/><feGaussianBlur stdDeviation='4'/><feOffset dx='5' result='o'/><feComposite in='SourceGraphic' in2='o'/>")?.shadows, [shadow(5, 0, 4, 0x00ff_0033)])
        XCTAssertEqual(try effect("<feDropShadow dx='1' flood-color='blue'/>")?.shadows, [shadow(1, 2, 2, 0x0000_ffff)])
        let alone = try XCTUnwrap(effect("<feOffset in='SourceAlpha' dy='2'/><feGaussianBlur stdDeviation='1'/>"))
        XCTAssertFalse(alone.drawsSource)
        XCTAssertEqual(try effect("<feGaussianBlur stdDeviation='1'/>", filter: "")?.isLinear, true)
        XCTAssertEqual(try effect("<feOffset in='SourceAlpha' dy='2'/><feGaussianBlur stdDeviation='1'/><feColorMatrix values='0 0 0 0 .5 0 0 0 0 0 0 0 0 0 0 0 0 0 1 0'/>\(merge)", filter: "")?.shadows.first?.color, 0xbc00_00ff)
    }

    func testFilterFunctions() throws {
        let c = try compile("<rect width='9' height='9' style='filter:blur(2px) drop-shadow(1px 2px 3px rgba(255, 0, 0, .5)) drop-shadow(blue 4px 5px)'/>")
        XCTAssertEqual(c.effects.map(\.blur), [2, 0, 0])
        XCTAssertEqual(c.effects.flatMap(\.shadows), [shadow(1, 2, 3, 0xff00_0080), shadow(4, 5, 0, 0x0000_ffff)])
        XCTAssertEqual(c.nodes.prefix(4).map(\.effect), [-1, 2, 1, 0])
        XCTAssertEqual(try compile("<rect width='9' height='9' filter='none'/>").nodes.count, 1)
    }

    func testOtherFiltersWarnAndDrawTheShape() throws {
        let ignored = ["filters other than blur and shadows are ignored"]
        for steps in ["<feTurbulence/>", "<feGaussianBlur stdDeviation='1 5'/>", "<feOffset dx='4'/>", "<feColorMatrix type='saturate' values='0'/>", "<feGaussianBlur stdDeviation='1' x='5'/>", "\(solid)<feBlend mode='multiply' in2='SourceGraphic'/>"] {
            XCTAssertNil(try effect(steps, warnings: ignored), steps)
        }
        for value in ["url(#none)", "blur(-1px)", "grayscale(1)", "blur(1px) sepia(1)", "blur(1px"] {
            XCTAssertEqual(try compile("<rect width='9' height='9' filter='\(value)'/>", warnings: ignored).nodes.count, 1, value)
        }
        XCTAssertEqual(try compile("<rect width='9' height='9' style='mix-blend-mode:multiply'/><style>path{mix-blend-mode:multiply}</style><path d='M0 0h1v1z'/>", warnings: ["mix-blend-mode is not supported and is ignored"]).nodes.count, 2)
    }

    func testTheEffectLiesInsideOfClipMaskAndOpacity() throws {
        let blur = "<filter id='f' x='-1' y='-1' width='3' height='3'><feGaussianBlur stdDeviation='1'/></filter><clipPath id='c'><rect width='5' height='5'/></clipPath>"
        let c = try compile("\(blur)<g transform='translate(7)'><rect x='1' width='9' height='9' opacity='.5' clip-path='url(#c)' filter='url(#f)' transform='scale(2)'/></g>")
        XCTAssertEqual(c.nodes.map(\.opacity), [0.5, 1, 1])
        XCTAssertEqual(c.nodes.map(\.clip), [0, -1, -1])
        XCTAssertEqual(c.nodes.map(\.effect), [-1, 0, -1])
        XCTAssertEqual(c.nodes.map { c.transform($0.transform) }, [CGAffineTransform(a: 2, b: 0, c: 0, d: 2, tx: 7, ty: 0), .identity, .identity])
        let used = try compile("\(blur)<defs><rect id='r' width='9' height='9'/></defs><use href='#r' x='3' filter='url(#f)'/>")
        XCTAssertEqual(c.transform(c.nodes[2].transform), .identity)
        XCTAssertEqual(used.transform(used.nodes[0].transform), CGAffineTransform(translationX: 3, y: 0))
    }

    func testTheRegionOfAFilterCuts() throws {
        func regions(_ region: String) throws -> [CGRect] {
            let c = try compile("<filter id='f' \(region)><feGaussianBlur stdDeviation='1'/></filter><rect x='10' width='40' height='20' filter='url(#f)'/>")
            return c.clips.map { c.outlineBox(c.clipNodes[Int($0.start)]) }
        }
        XCTAssertEqual(try regions(""), [])
        XCTAssertEqual(try regions("x='0' width='.5'"), [CGRect(x: 10, y: -2, width: 20, height: 24)])
        XCTAssertEqual(try regions("filterUnits='userSpaceOnUse' x='0' y='0' width='30' height='90'"), [CGRect(x: 0, y: 0, width: 30, height: 90)])
    }

    func testCurrentColorOfAShadow() throws {
        let green = try compile("<filter id='f' color='green'><feDropShadow dx='1' dy='2' stdDeviation='0' flood-color='currentColor'/></filter><rect width='9' height='9' filter='url(#f)'/>")
        XCTAssertEqual(green.effects.flatMap(\.shadows), [shadow(1, 2, 0, 0x0080_00ff)])
        let step = try compile("<filter id='f'><feDropShadow dx='1' dy='2' stdDeviation='0' flood-color='currentColor' color='red'/></filter><rect width='9' height='9' filter='url(#f)'/>")
        XCTAssertEqual(step.effects.flatMap(\.shadows), [shadow(1, 2, 0, 0xff00_00ff)])
        let named = try compile("<circle r='9' color='blue' filter='drop-shadow(currentColor 10 20)'/><circle r='9' color='blue' filter='drop-shadow(10 20)'/><circle r='9' color='blue' filter='drop-shadow(red 10 20)'/>")
        XCTAssertEqual(named.effects.flatMap(\.shadows), [shadow(10, 20, 0, 0x0000_ffff), shadow(10, 20, 0, 0xff00_00ff)])
        let ignored = ["filters other than blur and shadows are ignored"]
        XCTAssertEqual(try compile("<rect width='9' height='9' filter='drop-shadow(currentColor 1 2)'/>", warnings: ignored).effects, [])
        XCTAssertEqual(try compile("<rect width='9' height='9' filter='drop-shadow(1 2)'/>").effects.flatMap(\.shadows), [shadow(1, 2, 0, 0x0000_00ff)])
        XCTAssertEqual(try compile("<filter id='f'><feDropShadow flood-color='currentColor'/></filter><rect width='9' height='9' filter='url(#f)'/>", warnings: ignored).effects, [])
    }

    func testAFilterTakesWhatItLacksFromItsLink() throws {
        func regions(_ filters: String) throws -> [CGRect] {
            let c = try compile("<filter id='base' x='.5' height='1'><feGaussianBlur stdDeviation='1'/></filter>\(filters)<rect x='10' width='40' height='20' filter='url(#f)'/>")
            return c.clips.map { c.outlineBox(c.clipNodes[Int($0.start)]) }
        }
        let expected = [CGRect(x: 30, y: 4, width: 48, height: 20)]
        XCTAssertEqual(try regions("<filter id='f' y='.2' href='#base'/>"), expected)
        XCTAssertEqual(try regions("<filter id='f' y='.2' href='#base'><feGaussianBlur stdDeviation='1'/></filter>"), expected)
        XCTAssertEqual(try regions("<filter id='f' y='.2' href='#mid'/><filter id='mid' href='#base'/>"), expected)
        let loop = try compile("<filter id='f' href='#f'><feGaussianBlur stdDeviation='1'/></filter><rect width='9' height='9' filter='url(#f)'/>")
        XCTAssertEqual(loop.effects.count, 1)
    }

    func testTheRegionCutsWhatGoesIn() throws {
        let c = try compile("<filter id='f' x='.2' y='0' width='.5' height='1'><feGaussianBlur stdDeviation='2'/></filter><rect width='40' height='20' filter='url(#f)'/>")
        XCTAssertEqual(c.nodes.map(\.effect), [-1, -1, 0, -1, -1])
        XCTAssertEqual(c.nodes.map(\.clip), [-1, 0, -1, 0, -1])
        XCTAssertEqual(c.clips.count, 1)
        let inside = try compile("<filter id='f' x='-1' y='-1' width='3' height='3'><feGaussianBlur stdDeviation='2'/></filter><rect width='40' height='20' filter='url(#f)'/>")
        XCTAssertEqual(inside.clips.count, 0)
        let reach = try compile("<filter id='f' x='0' y='0' width='1' height='1'><feGaussianBlur stdDeviation='2'/></filter><rect width='40' height='20' filter='url(#f)'/>")
        XCTAssertEqual(reach.nodes.map(\.clip), [-1, 0, -1, -1])
    }

    func testAFilterThatCannotDrawHidesTheShape() throws {
        func shapes(_ filter: String, _ element: String = "<rect x='20' y='20' width='60' height='60' filter='url(#f)'/>") throws -> Int {
            try compile("\(filter)\(element)<rect width='5' height='5'/>").nodes.filter { !$0.group }.count
        }
        XCTAssertEqual(try shapes("<filter id='f'/>"), 1)
        XCTAssertEqual(try shapes("<filter id='f' width='-50'><feGaussianBlur stdDeviation='2'/></filter>"), 1)
        XCTAssertEqual(try shapes("<filter id='f' height='0'><feGaussianBlur stdDeviation='2'/></filter>"), 1)
        XCTAssertEqual(try shapes("<filter id='f'><feGaussianBlur stdDeviation='1'/></filter>", "<line x1='50' y1='20' x2='50' y2='80' stroke='red' stroke-width='9' filter='url(#f)'/>"), 1)
        XCTAssertEqual(try shapes("<filter id='f' filterUnits='userSpaceOnUse' x='0' y='0' width='99' height='99'><feGaussianBlur stdDeviation='1'/></filter>", "<line x1='50' y1='20' x2='50' y2='80' stroke='red' stroke-width='9' filter='url(#f)'/>"), 2)
        XCTAssertEqual(try shapes("<filter id='f'><feGaussianBlur stdDeviation='2'/></filter>"), 2)
    }

    func testAnEffectOnTooLargeAnAreaIsReported() throws {
        let large = ["an effect on more than \(VectorEffectBudget.largestGroup) pixels at the size of the drawing is drawn without the effect"]
        XCTAssertEqual(try compile("<rect width='2500' height='2500' filter='blur(2px)'/>", warnings: large).effects.count, 1)
        XCTAssertEqual(try compile("<filter id='f'><feGaussianBlur stdDeviation='2'/></filter><rect width='2500' height='2500' filter='url(#f)'/>", warnings: large).effects.count, 1)
        XCTAssertEqual(try compile("<rect width='800' height='800' filter='blur(2px)'/>").effects.count, 1)
        XCTAssertEqual(try compile("<rect width='1700' height='1700' filter='blur(2px)'/>").effects.count, 1)
        let heavy = ["an effect on more than 2396745 pixels at the size of the drawing is drawn without the effect"]
        XCTAssertEqual(try compile("<rect width='1700' height='1700' filter='drop-shadow(1px 1px 1px red) drop-shadow(1px 1px 1px red) drop-shadow(1px 1px 1px red) blur(2px)'/>", warnings: heavy).effects.count, 1)
        XCTAssertEqual(try compile("<filter id='f' filterUnits='userSpaceOnUse' x='0' y='0' width='100' height='100'><feGaussianBlur stdDeviation='2'/></filter><rect width='2500' height='2500' filter='url(#f)'/>").effects.count, 1)
    }

    func testAnOlderReaderDrawsWithoutTheEffects() throws {
        let c = try compile("<path d='M0 0h9' stroke='red' stroke-dasharray='3 2'/><rect width='9' height='9' filter='drop-shadow(-3px 2px 1px #12345678)'/>")
        var old = c
        old.dashes += VectorEffect.pack(c.effects, c.nodes)
        old.effects = []
        for index in old.nodes.indices { old.nodes[index].effect = -1 }
        XCTAssertNil(old.validate(.app))
        XCTAssertEqual(LoomVector(old).encoded(), LoomVector(c).encoded())
        for broken in [old.dashes.count - 1, old.dashes.count - 3, old.dashes.count - 4, 2] {
            var damaged = old
            damaged.dashes[broken] = 77
            let read = try LoomVector.decode(LoomVector(damaged).encoded()).content
            XCTAssertTrue(read.effects.isEmpty || read.validate(.app) == nil)
        }
        XCTAssertEqual(LoomVector(try compile("<rect width='9' height='9'/>")).encoded().count, 92)
    }

    func testLayersThatDoubleWithEveryStepEndTheFilter() throws {
        let ignored = ["filters other than blur and shadows are ignored"]
        for step in ["<feMerge><feMergeNode/><feMergeNode/></feMerge>", "<feBlend/>", "<feComposite/>"] {
            XCTAssertNil(try effect(String(repeating: step, count: 40), warnings: ignored), step)
            XCTAssertNil(try effect("<feOffset in='SourceAlpha' dy='2'/>" + String(repeating: step, count: 40), warnings: ignored), step)
        }
        let shapes = String(repeating: "<rect width='9' height='9' filter='url(#f)'/>", count: 20)
        XCTAssertEqual(try compile("<filter id='f' x='-9' y='-9' width='99' height='99'><feGaussianBlur stdDeviation='1'/></filter>\(shapes)").effects.count, 1)
    }

    func testTooManyEffectsAreLeftOutTogether() throws {
        let one = (0..<20).map { "<rect width='9' height='9' filter='blur(\($0 + 1)px)'/>" }.joined()
        XCTAssertEqual(try compile(one, limits: .skinIcon, warnings: ["filters need more than the limits allow and are ignored"]).nodes.count, 20)
        XCTAssertEqual(try compile(one).effects.count, 20)
    }
}

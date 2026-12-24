import LoomGeometry
import XCTest
@testable import LoomCompiler
@testable import LoomCore

final class SVGMaskTests: XCTestCase {
    private func compile(_ body: String, warnings expected: [String] = []) throws -> VectorContent {
        let (vector, warnings) = try LoomSVG.compile("<svg viewBox='0 0 100 100'>\(body)</svg>")
        XCTAssertEqual(warnings, expected, body)
        XCTAssertEqual(try LoomVector.decode(vector.encoded()), vector)
        XCTAssertNil(vector.content.validate(.app))
        return vector.content
    }

    private func clipBoxes(_ c: VectorContent) -> [CGRect] {
        c.nodes.filter { $0.clip >= 0 }.map { node in
            let clip = c.clips[Int(node.clip)]
            return c.clipNodes[Int(clip.start)..<Int(clip.end)].map { c.outlineBox($0, c.transform($0.transform).concatenating(c.transform(clip.transform))) }.reduce(nil) { $0?.union($1) ?? $1 } ?? .zero
        }
    }

    private let shape = "<rect width='40' height='40' fill='red' mask='url(#m)'/>"
    private let ignored = ["a mask of anything but plain shapes is ignored"]

    func testWhiteShapesClip() throws {
        for body in ["<mask id='m'><rect x='10' width='9' height='9' fill='white'/><rect x='12' width='9' height='9' fill='#fff'/></mask>",
                     "<defs><rect id='r' x='10' width='11' height='9'/></defs><mask id='m' fill='white'><use href='#r'/></mask>",
                     "<mask id='m' mask-type='alpha'><rect x='5' width='5.5' height='4.5' transform='scale(2)' fill='navy'/></mask>",
                     "<mask id='m' style='mask-type:alpha'><rect x='10' width='11' height='9' fill='currentColor'/></mask>",
                     "<mask id='m'><rect width='90' height='90'/><rect x='10' width='11' height='9' fill='white'/></mask>"] {
            let c = try compile("\(body)\(shape)")
            XCTAssertEqual(clipBoxes(c), [CGRect(x: 10, y: 0, width: 11, height: 9)], body)
            XCTAssertEqual(c.nodes.map(\.opacity), [1, 1], body)
            XCTAssertEqual(c.nodes.last?.fill, .color(0xff00_00ff), body)
        }
    }

    func testAnEvenGrayIsAnOpacity() throws {
        let c = try compile("<mask id='m'><g opacity='.5'><circle r='9' fill='white' fill-opacity='.5'/></g></mask>\(shape)")
        XCTAssertEqual(c.nodes[0].opacity, 0.25, accuracy: 1e-4)
        XCTAssertEqual(try compile("<mask id='m'><circle r='9' fill='#808080'/></mask>\(shape)").nodes[0].opacity, 0.502, accuracy: 1e-3)
        XCTAssertEqual(try compile("<mask id='m' color-interpolation='linearRGB'><circle r='9' fill='#808080'/></mask>\(shape)").nodes[0].opacity, 0.216, accuracy: 1e-3)
    }

    func testAMaskWithoutLightHidesTheElement() throws {
        for mask in ["<mask id='m'/>", "<mask id='m'><rect width='9' height='9'/></mask>", "<mask id='m'><rect width='9' height='9' fill='white' display='none'/></mask>", "<mask id='m' width='0'><rect width='9' height='9' fill='white'/></mask>"] {
            XCTAssertEqual(try compile("\(mask)<g><path d='M0 0h1v1z'/>\(shape)</g>").nodes.count, 1, mask)
        }
        XCTAssertEqual(try compile("<mask id='m'><rect width='99' height='99' fill='white'/></mask><path d='M0 5h9' stroke='red' mask='url(#m)'/>").nodes.count, 0)
        XCTAssertEqual(try compile("<mask id='m'><rect width='99' height='99' fill='white'/></mask><path d='M10 50h80' stroke='red' mask='url(#m)' transform='rotate(25 50 50)'/>").nodes.count, 0)
        XCTAssertEqual(try compile(shape, warnings: ["missing mask reference"]).nodes.count, 1)
    }

    func testTheRegionCutsWhatReachesOutside() throws {
        let light = "<rect x='-50' y='-50' width='200' height='200' fill='white'/>"
        XCTAssertEqual(clipBoxes(try compile("<mask id='m' maskUnits='userSpaceOnUse' x='5' y='5' width='10' height='20'>\(light)</mask>\(shape)")).first, CGRect(x: 5, y: 5, width: 10, height: 20))
        XCTAssertEqual(clipBoxes(try compile("<mask id='m' x='.5' width='25%'>\(light)</mask>\(shape)")).first, CGRect(x: 20, y: -4, width: 10, height: 48))
        XCTAssertEqual(clipBoxes(try compile("<mask id='m'>\(light)</mask>\(shape)")).count, 1)
        XCTAssertEqual(clipBoxes(try compile("<mask id='m'>\(light)</mask><rect width='40' height='40' stroke-width='20' stroke='red' mask='url(#m)'/>")).first, CGRect(x: -4, y: -4, width: 48, height: 48))
        XCTAssertEqual(clipBoxes(try compile("<mask id='m' maskContentUnits='objectBoundingBox'><rect x='.25' width='.5' height='1' fill='white'/></mask><g transform='translate(8)'>\(shape)</g>")).first, CGRect(x: 18, y: 0, width: 20, height: 40))
    }

    func testDarkShapesCutHoles() throws {
        let white = "<rect width='90' height='90' fill='white'/>"
        for hole in ["<rect x='10' y='10' width='20' height='20'/>", "<g transform='translate(10 10) scale(2)'><path d='M0 0h10v10h-10z' fill='#000'/></g>", "<path fill-rule='evenodd' d='M10 10h20v20h-20z'/>"] {
            let c = try compile("<mask id='m'>\(white)\(hole)<rect width='90' height='90' opacity='0'/></mask>\(shape)")
            XCTAssertEqual(c.nodes.count, 3, hole)
            let node = try XCTUnwrap(c.clipNodes.last), t = c.transform(node.transform)
            XCTAssertTrue(node.evenOdd, hole)
            let corners = stride(from: Int(node.pointStart), to: c.points.count, by: 2).map { CGPoint(x: CGFloat(c.points[$0]), y: CGFloat(c.points[$0 + 1])).applying(t) }
            XCTAssertEqual(corners.prefix(4).map(\.x), [-52, 92, 92, -52], hole)
            XCTAssertEqual(corners.dropFirst(4).prefix(4).map(\.y), [10, 10, 30, 30], hole)
        }
        XCTAssertEqual(try compile("<mask id='m'>\(white)<circle cx='9' cy='9' r='5'/><circle cx='30' cy='9' r='5'/></mask>\(shape)").clips.count, 3)
    }

    func testTheBoxOfAPatternedShapeIsTheShape() throws {
        let pattern = "<pattern id='p' patternUnits='userSpaceOnUse' width='30' height='30'><rect width='30' height='30' fill='red'/></pattern>"
        let half = "<mask id='m' maskContentUnits='objectBoundingBox'><rect width='.5' height='1' fill='white'/></mask>"
        XCTAssertEqual(clipBoxes(try compile("\(pattern)\(half)<rect x='10' y='10' width='40' height='20' fill='url(#p)' mask='url(#m)'/>")).prefix(2), [CGRect(x: 6, y: 8, width: 48, height: 24), CGRect(x: 10, y: 10, width: 20, height: 20)])
    }

    func testAGradientFadesASingleShape() throws {
        let gradient = "<linearGradient id='g'><stop stop-color='white'/><stop offset='1' stop-color='white' stop-opacity='0'/></linearGradient>"
        let mask = "<mask id='m'><rect width='20' height='20' fill='url(#g)'/></mask>"
        let c = try compile("\(gradient)\(mask)<rect x='10' width='40' height='40' fill='red' fill-opacity='.5' mask='url(#m)'/>")
        let faded = try XCTUnwrap(c.gradients.last), rectangle = try XCTUnwrap(c.nodes.last)
        XCTAssertEqual(rectangle.fill, .gradient(Int32(c.gradients.count - 1)))
        XCTAssertEqual(rectangle.fillOpacity, 0.5)
        XCTAssertTrue(faded.userSpace)
        XCTAssertEqual(c.transform(faded.transform), CGAffineTransform(scaleX: 20, y: 20))
        XCTAssertEqual(faded.colors.first, 0xff00_00ff)
        XCTAssertEqual(faded.colors.last, 0xff00_0000)
        XCTAssertEqual(clipBoxes(c), [CGRect(x: 0, y: 0, width: 20, height: 20)])
        let round = "<radialGradient id='g'><stop stop-color='white' stop-opacity='0'/><stop offset='1' stop-color='black'/></radialGradient>"
        let ring = try XCTUnwrap(try compile("\(round)\(mask)\(shape)").gradients.last)
        for (offset, color) in zip(ring.offsets, ring.colors) { XCTAssertEqual(Float(color & 0xff), offset * (1 - offset) * 255, accuracy: 2) }
        XCTAssertEqual(ring.offsets, ring.offsets.sorted())
        XCTAssertGreaterThan(ring.offsets.count, 4)
        XCTAssertEqual(try compile("\(gradient)\(mask)<g mask='url(#m)'><rect width='9' height='9'/><rect width='9' height='9'/></g>", warnings: ignored).nodes.count, 2)
    }

    func testMaskModeOfTheElementComesBeforeTheTypeOfTheMask() throws {
        func count(_ mode: String, _ type: String = "luminance", warnings: [String] = []) throws -> Int {
            try compile("<mask id='m' mask-type='\(type)'><rect width='9' height='9'/></mask><rect width='5' height='5' \(mode) mask='url(#m)'/>", warnings: warnings).nodes.count
        }
        for mode in ["style='mask-mode:alpha'", "style='mask-mode: Alpha, luminance'"] { XCTAssertEqual(try count(mode), 2, mode) }
        for mode in ["", "style='mask-mode:luminance'", "style='mask-mode:match-source'", "style='mask-mode:alpha, wrong'"] { XCTAssertEqual(try count(mode), 0, mode) }
        XCTAssertEqual(try count("style='mask-mode:luminance'", "alpha"), 0)
        XCTAssertEqual(try count("style='mask-mode:match-source'", "alpha"), 2)
        XCTAssertEqual(try count("mask-mode='alpha'", warnings: ["mask-mode is only read from the style attribute"]), 0)
    }

    func testOtherMasksWarnAndDrawTheElement() throws {
        let white = "<rect width='40' height='40' fill='white'/>"
        for content in ["\(white)<path d='M0 0h9v9h-9zM2 2h5v5h-5z'/>", "\(white)<path d='M0 0L9 9H0L9 0z'/>", "\(white)<circle r='5'/>\(white)", "\(white)<circle r='5' opacity='.5'/>", "<path d='M0 0h9' stroke='white'/>", "<circle r='5' fill='gray'/><circle r='6' fill='gray'/>", "<circle r='5' fill='gray'/>\(white)", "<circle r='5' fill='currentColor'/>"] {
            let c = try compile("<mask id='m'>\(content)</mask>\(shape)", warnings: ignored)
            XCTAssertEqual(c.nodes.count, 1, content)
            XCTAssertEqual(c.nodes[0].clip, -1, content)
        }
    }

    func testMasksStayWithinTheLimits() throws {
        let ignored = ["masks need more than the limits allow and are ignored"], white = "<rect width='8' height='8' fill='white'/>"
        let one = "<mask id='m'>\(white)</mask>"
        let icon = try LoomSVG.compile("<svg viewBox='0 0 9 9'>\(one)\(String(repeating: shape, count: 17))</svg>", limits: .skinIcon)
        XCTAssertEqual(icon.vector.content.nodes.count, 17)
        XCTAssertEqual(icon.warnings, ignored)
        let chain = (0..<5_000).map { "<mask id='m\($0)' mask='url(#m\($0 + 1))'>\(white)</mask>" }.joined()
        XCTAssertEqual(try compile("\(chain)<rect width='9' height='9' fill='red' mask='url(#m0)'/>", warnings: ignored).nodes.count, 1)
        func holes(_ count: Int) -> String { (0..<count).map { "<rect x='\($0)' width='.5' height='.5'/>" }.joined() }
        let other = "<mask id='o'>\(white)</mask><rect width='4' height='4' mask='url(#o)'/>"
        XCTAssertEqual(try compile("<mask id='m'>\(white)\(holes(13))</mask>\(shape)\(other)", warnings: self.ignored).nodes.count, 3)
        XCTAssertEqual(try compile("<mask id='m'>\(white)\(holes(12))</mask>\(shape)").nodes.count, 14)
    }

    func testAnOutlineIsOnlyReadUpToItsLimit() throws {
        let c = try compile("<path d='\(String(repeating: "M0 0", count: 1_000))'/><path d='M0 0h1v1zM2 2Q3 3 4 2'/>")
        XCTAssertNil(c.polygons(c.nodes[0], limit: 999))
        XCTAssertEqual(c.polygons(c.nodes[0], limit: 1_000)?.count, 1_000)
        XCTAssertEqual(c.polygons(c.nodes[1], limit: 256)?.map(\.count), [3, 9])
        XCTAssertFalse(c.isSimple(c.nodes[0]))
        XCTAssertTrue(c.isSimple(c.nodes[1]))
    }

    func testAMaskWithSomethingIgnoredIsLeftOut() throws {
        let left = "a mask with something that is ignored is left out"
        for (content, warning) in [("<image href='a.png' width='9' height='9'/>", "images are not supported and are ignored"), ("<text>a</text>", "text is not supported; convert it to paths"),
                                   ("<rect width='9' height='9' fill='white'/><image href='a.png'/>", "images are not supported and are ignored"),
                                   ("<pattern id='p' width='1' height='1'><rect width='1' height='1'/></pattern><path d='M0 0h9' fill='none' stroke='url(#p)'/>", "patterns on strokes are not supported and are ignored")] {
            let c = try compile("<mask id='m'>\(content)</mask>\(shape)", warnings: [warning, left])
            XCTAssertEqual(c.nodes.map(\.fill), [.color(0xff00_00ff)], content)
            XCTAssertTrue(c.clips.isEmpty, content)
        }
        let around = try compile("<g filter='url(#f)'><mask id='m'><rect width='10' height='10' fill='white'/></mask></g>\(shape)", warnings: ["filters other than blur and shadows are ignored"])
        XCTAssertEqual(clipBoxes(around), [CGRect(x: 0, y: 0, width: 10, height: 10)])
        let round = "<clipPath id='c' clipPathUnits='objectBoundingBox'><circle cx='.5' cy='.5' r='.5'/></clipPath>"
        XCTAssertEqual(try compile("\(round)<mask id='m'><rect width='10' height='10' fill='white' clip-path='url(#c)'/></mask>\(shape)", warnings: ignored).nodes.count, 1)
    }

    func testValuesThatAreNoReferenceWarn() throws {
        for value in ["linear-gradient(red, blue)", "url(#m) center", "url(#m), url(#m)", "inherit"] {
            XCTAssertEqual(try compile("<mask id='m'/><rect width='9' height='9' style='mask:\(value)'/>", warnings: ["mask takes only url(#id); \(value) is ignored"]).nodes.count, 1)
        }
        XCTAssertEqual(try compile("<rect width='9' height='9' mask='url(#none)'/>", warnings: ["missing mask reference"]).nodes.count, 1)
        XCTAssertEqual(try compile("<rect width='9' height='9' mask='url(a.svg#m)'/>", warnings: ["external references are ignored", "missing mask reference"]).nodes.count, 1)
        XCTAssertEqual(try compile("<rect width='9' height='9' style='mask: none '/>").nodes.count, 1)
    }

    func testMasksOfMarkersAndClipShapesWarn() throws {
        let mask = "<mask id='m'><rect width='9' height='9' fill='white'/></mask>"
        XCTAssertEqual(try compile("\(mask)<marker id='a' mask='url(#m)'><path d='M0 0h1v1z'/></marker><path d='M0 0h9' stroke='red' marker-start='url(#a)'/>", warnings: ["a mask on a marker is ignored"]).nodes.filter { !$0.group }.count, 2)
        XCTAssertEqual(try compile("\(mask)<clipPath id='c'><rect width='5' height='5' mask='url(#m)'/></clipPath><rect width='9' height='9' clip-path='url(#c)'/>", warnings: ["a mask inside a clipPath is ignored"]).clips.count, 1)
    }

    func testNestedMasksAndCycles() throws {
        let small = "<mask id='a'><rect width='5' height='5' fill='gray'/></mask>", white = "<rect width='8' height='8' fill='white'"
        for mask in ["<mask id='m' mask='url(#a)'>\(white)/></mask>", "<mask id='m'>\(white) mask='url(#a)'/></mask>"] {
            let c = try compile("\(small)\(mask)\(shape)")
            XCTAssertEqual(clipBoxes(c).sorted { $0.width < $1.width }, [CGRect(x: 0, y: 0, width: 5, height: 5), CGRect(x: 0, y: 0, width: 8, height: 8)], mask)
            XCTAssertEqual(c.nodes.map(\.opacity).reduce(1, *), 0.502, accuracy: 1e-3, mask)
        }
        XCTAssertNoThrow(try compile("<mask id='m' mask='url(#m)'>\(white)/></mask>\(shape)", warnings: ["a mask cycle is ignored"]))
        XCTAssertNoThrow(try compile("<mask id='m'>\(white) mask='url(#m)'/></mask>\(shape)", warnings: ["a mask cycle is ignored"]))
    }
}

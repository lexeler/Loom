import LoomGeometry
@testable import LoomCore
import XCTest

final class RadialMarksTests: XCTestCase {
    private func body(_ content: RadialFrame.Content, alpha: CGFloat = 1, scale: CGFloat = 1, old: RadialFrame.Content? = nil, oldAlpha: CGFloat = 0, oldScale: CGFloat = 1, flow: CGFloat? = nil) -> RadialBodyKey {
        RadialBodyKey(content: content, alpha: alpha, scale: scale, old: old, oldAlpha: oldAlpha, oldScale: oldScale, flow: flow)
    }

    private func marks(_ body: RadialBodyKey, diameter: CGFloat = 50, lineWidth: CGFloat = 2, twist: Bool = true, scale: CGFloat = 2, cancelIcon: Bool = false, minStemLength: CGFloat = 0.5) -> [RadialMark] {
        body.marks(diameter: diameter, lineWidth: lineWidth, twist: twist, scale: scale, hasCancelIcon: cancelIcon, minStemLength: minStemLength)
    }

    private func lines(_ mark: RadialMark?) -> (lines: [[LoomPoint]], width: CGFloat) {
        guard case let .strokes(lines, width)? = mark?.drawing else { return ([], 0) }
        return (lines, width)
    }

    func testTheOldGlyphLiesUnderTheNewOne() {
        let swap = marks(body(.glyph(.play), alpha: 0.75, scale: 0.9, old: .glyph(.success), oldAlpha: 0.25, oldScale: 0.7))
        XCTAssertEqual(swap.map(\.drawing), [RadialGlyph.success, .play].map { RadialGlyphDrawing($0, diameter: 50, ringInnerRadius: 21, hasCancelIcon: false) })
        XCTAssertEqual(swap.map(\.alpha), [0.25, 0.75])
        XCTAssertEqual(swap.map(\.scale), [0.7, 0.9])
        XCTAssertEqual(marks(body(.glyph(.play), old: .glyph(.success), oldAlpha: 0.001)).count, 1)
        XCTAssertEqual(marks(body(.glyph(.play), alpha: 0.001, old: .glyph(.success), oldAlpha: 1)).count, 1)
    }

    func testAGlyphWithoutAnOldOneIsWhole() {
        let mark = marks(body(.glyph(.play), alpha: 0.5, scale: 0.8)).first
        XCTAssertEqual(mark?.alpha, 1)
        XCTAssertEqual(mark?.scale, 1)
        XCTAssertTrue(marks(body(.glyph(.none))).isEmpty)
    }

    func testEveryLineOfAGlyphIsAMark() {
        XCTAssertEqual(marks(body(.glyph(.remote))).map { lines($0).lines.map(\.count) }, [[2], [3]])
        XCTAssertEqual(marks(body(.glyph(.fetching))).map { lines($0).lines.map(\.count) }, [[2], [2]])
        XCTAssertEqual(marks(body(.glyph(.fetching)), cancelIcon: true).map(\.drawing), [.cancelIcon])
    }

    func testACrossFitsInsideTheRingOfItsWidth() {
        for (twist, reach) in [(true, CGFloat(0.5)), (false, 5)] {
            let line = lines(marks(body(.glyph(.fetching)), diameter: 20, lineWidth: 3, twist: twist).first).lines.first
            XCTAssertEqual(line?.first?.x ?? 0, 10 - reach * CGFloat(0.5).squareRoot(), accuracy: 0.0001)
        }
    }

    func testAMorphLosesItsStemBelowHalfAPoint() {
        let start = marks(body(.morph(0, stem: true)))
        XCTAssertEqual(lines(start.first).lines, [[LoomPoint(x: 25, y: 17), LoomPoint(x: 25, y: 34)]])
        XCTAssertEqual(lines(start.last).lines, [[LoomPoint(x: 17.5, y: 27.5), LoomPoint(x: 25, y: 35)], [LoomPoint(x: 32.5, y: 27.5), LoomPoint(x: 25, y: 35)]])
        XCTAssertEqual(marks(body(.morph(0.97, stem: true))).count, 2)
        XCTAssertEqual(marks(body(.morph(0.98, stem: true))).count, 1)
        XCTAssertEqual(marks(body(.morph(0.98, stem: true)), minStemLength: 0.01).count, 2)
        XCTAssertEqual(marks(body(.morph(0, stem: false))), Array(start.dropFirst()))
        XCTAssertEqual(lines(marks(body(.morph(0.5, stem: false)), diameter: 20).first).width, 1.65, accuracy: 0.0001)
    }

    func testTheFlowingStemIsTheLastMarkAndEndsInTheRing() {
        func stem(_ flow: CGFloat) -> (lines: [[LoomPoint]], width: CGFloat) {
            let flowing = marks(body(.morph(0.5, stem: false), flow: flow), diameter: 51, lineWidth: 3, scale: 1)
            XCTAssertEqual(flowing.count, 2)
            return lines(flowing.last)
        }
        XCTAssertEqual([0, 0.5, 1].map { stem($0).width }, [2, 2.5, 3])
        XCTAssertEqual(stem(0).lines.first?.first, RadialProgressGlyphGeometry.arrow(diameter: 51).stem.from)
        let end = stem(1).lines.first ?? []
        XCTAssertGreaterThan(end.count, 2)
        for point in end { XCTAssertEqual(hypot(point.x - 25.5, point.y - 25), 19.5, accuracy: 0.01) }
    }
}

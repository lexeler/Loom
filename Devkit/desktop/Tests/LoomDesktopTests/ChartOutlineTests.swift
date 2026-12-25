import CLoomHost
@testable import LoomDesktop
@testable import LoomRenderer
import LoomCore
import XCTest

final class ChartOutlineTests: XCTestCase {
    private static var drawing: (() -> Void)?
    private static let size = CGSize(width: 320, height: 240)

    private static func source(_ type: String) -> String {
        """
        state kind = "\(type)"
        state shift = 0
        state room = 320
        state tint = "#3497ED"
        state shown = [0.2, 0.8]
        state visible = ["a", "b"]
        state moves = false
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                let days = map(range(90), i => 1704067200 + i * 86400)
                let up = map(days, (d, i) => 100 + i * 3 + i * 37 % 41)
                let down = map(days, (d, i) => 400 - i + i * 53 % 29)
                let series = [["id": "a", "name": "A", "color": tint, "darkColor": tint, "values": up], ["id": "b", "name": "B", "color": "#FF9500", "darkColor": "#FF9500", "values": down]]
                VStack(spacing: 0, alignment: .leading) {
                    Chart(type: kind, series: series, x: days, range: shown, visible: visible, dualAxis: kind == "line", animated: moves).frame(width: 300, height: 180).id("chart")
                    ChartPreview(type: kind, series: series, x: days, range: shown, visible: visible, animated: moves).frame(width: 300, height: 48).id("preview")
                }.offset(x: shift, y: 0)
            }.frame(width: room, height: 240).clip()
        }.frame(width: 320, height: 240, alignment: .topLeading)
        """
    }

    private func stage(_ type: String, _ state: [String: Value] = [:], theme: String = "Day") throws -> PaintStage {
        let stage = try PaintStage(Self.source(type), Self.size, theme: theme)
        state.forEach { stage.session.runtime.set($0.key, $0.value) }
        return stage
    }

    private func find(_ id: String, _ stage: PaintStage) throws -> Element {
        func search(_ e: Element) -> Element? { e.style.id == id ? e : e.children.lazy.compactMap(search).first }
        return try XCTUnwrap(stage.session.runtime.root.flatMap(search))
    }

    private func outlines(_ stage: PaintStage) throws -> [ChartOutline] {
        try [ChartState.of(find("chart", stage)).outlines, ChartPreview.of(find("preview", stage)).outlines]
            .flatMap { $0.known.sorted { $0.key < $1.key }.map(\.value) }
    }

    @discardableResult
    private func picture(_ stage: PaintStage, _ steps: () -> Void..., last: Double) throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer {
            Self.drawing = nil
            try? FileManager.default.removeItem(at: file)
        }
        return try withoutActuallyEscaping({ steps.forEach { $0() } }) { run in
            Self.drawing = {
                run()
                _ = stage.frame(last)
                ChartOutlineTests.drawing = { _ = stage.frame(last) }
            }
            XCTAssertTrue(loom_host_capture(file.path, Float(Self.size.width), Float(Self.size.height), 1, { _, _, _, _ in ChartOutlineTests.drawing?() },
                                            { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
            Self.drawing = nil
            return try Data(contentsOf: file)
        }
    }

    func testAChartThatStaysIsFoundByItsOutlines() throws {
        for type in ["line", "area", "step", "stackedArea", "percent", "bars", "stackedBars"] {
            let still = try stage(type)
            let twice = try picture(still, {
                _ = still.frame(0)
                let first = (try? self.outlines(still)) ?? []
                _ = still.frame(0.1)
                let second = (try? self.outlines(still)) ?? []
                XCTAssertGreaterThanOrEqual(first.count, 4, type)
                XCTAssertEqual(first.map(ObjectIdentifier.init), second.map(ObjectIdentifier.init), type)
                for outline in second {
                    XCTAssertNotEqual(outline.kept, 0, type)
                    outline.draw(0xff) { XCTFail(type) }
                }
            }, last: 0.2)
            XCTAssertEqual(twice, try picture(stage(type), last: 0.2), type)
        }
    }

    func testAnOutlineIsNotSentWhileItsAreaIsHidden() throws {
        let stage = try stage("line")
        try picture(stage, {
            _ = stage.frame(0)
            let outline = ChartOutline(.line((0..<20).map { CGPoint(x: Double($0 * 5), y: Double($0 % 3)) }), .line, at: Affine())
            var sent = 0
            func draw() { outline.draw(0xff) { sent += 1; loom_path_stroke(0xff, 1, 1, 1) } }
            loom_clip_push(0, 0, 0, 0)
            draw()
            loom_clip_pop()
            XCTAssertEqual(sent, 0)
            draw()
            draw()
            XCTAssertEqual(sent, 1)
            XCTAssertNotEqual(outline.kept, 0)
        }, last: 0.1)
    }

    func testHidingASeriesLeavesTheOutlineOfTheOther() throws {
        let moving = try stage("line", ["moves": .bool(true)])
        try picture(moving, {
            guard let chart = try? self.find("chart", moving) else { return XCTFail() }
            _ = moving.frame(0)
            let kept = ChartState.of(chart).outlines.known[0]?.kept
            XCTAssertGreaterThan(kept ?? 0, 0)
            moving.session.runtime.set("visible", .list([.string("a")]))
            var weights: Set<[Double]> = []
            for time in [1, 1.02, 1.04, 1.06, 1.08] {
                _ = moving.frame(time)
                weights.insert(ChartState.of(chart).motion.weights)
                XCTAssertEqual(ChartState.of(chart).outlines.known[0]?.kept, kept)
            }
            XCTAssertGreaterThan(weights.count, 2)
        }, last: 5)
    }

    func testAChartFollowsItsPlaceRangeColorAndSeries() throws {
        let changes: [(String, Value)] = [("shift", .double(7.5)), ("tint", .string("#AF52DE")), ("room", .int(170)), ("shown", .list([.double(0.4), .double(1)])),
                                          ("visible", .list([.string("b")])), ("kind", .string("step"))]
        for type in ["line", "area", "stackedBars"] {
            var earlier = try picture(stage(type), last: 5)
            for count in changes.indices {
                let changed = try stage(type), before = changes[..<count], (name, value) = changes[count]
                before.forEach { changed.session.runtime.set($0.0, $0.1) }
                let shot = try picture(changed, {
                    _ = changed.frame(0)
                    _ = changed.frame(0.1)
                    changed.session.runtime.set(name, value)
                    _ = changed.frame(4)
                }, last: 5)
                XCTAssertEqual(shot, try picture(stage(type, Dictionary(uniqueKeysWithValues: before + [(name, value)])), last: 5), "\(type) \(name)")
                XCTAssertNotEqual(shot, earlier, "\(type) \(name)")
                earlier = shot
            }
        }
    }

    func testAChartFollowsThePointerScaleAndTheme() throws {
        let night = try Palette(file: nil, name: "Night")
        for type in ["line", "bars", "stackedBars"] {
            let changes: [(String, (PaintStage) -> Void)] = [
                ("pointer", { stage in
                    stage.painter.hoveredChart = try? self.find("chart", stage)
                    stage.painter.chartPointer = CGPoint(x: 150, y: 90)
                }),
                ("scale", { $0.painter.scale = 2 }),
                ("theme", { $0.painter.type.palette = night }),
            ]
            let plain = try picture(stage(type), last: 5)
            for (name, change) in changes {
                let changed = try stage(type), fresh = try stage(type)
                let shot = try picture(changed, {
                    _ = changed.frame(0)
                    _ = changed.frame(0.1)
                    change(changed)
                    _ = changed.frame(4)
                }, last: 5)
                let expected = try picture(fresh, {
                    _ = fresh.session.layout(in: Self.size)
                    change(fresh)
                    _ = fresh.frame(4)
                }, last: 5)
                XCTAssertEqual(shot, expected, "\(type) \(name)")
                if name != "scale" { XCTAssertNotEqual(shot, plain, "\(type) \(name)") }
            }
        }
    }

    func testTheCrosshairStandsWithoutATooltipWhenNoSeriesIsShown() throws {
        let hidden = ["visible": Value.list([.bool(false), .bool(false)])], pointed = try stage("line", hidden)
        let shot = try picture(pointed, {
            _ = pointed.frame(0)
            pointed.painter.hoveredChart = try? self.find("chart", pointed)
            pointed.painter.chartPointer = CGPoint(x: 150, y: 90)
        }, last: 1)
        XCTAssertNil(ChartState.of(try find("chart", pointed)).tooltip)
        XCTAssertNotEqual(shot, try picture(stage("line", hidden), last: 1))
    }

    func testARangeChosenUnderARestingPointerKeepsTheTooltipOfTheDayThatLiesThere() throws {
        let pointed = try stage("line", [:])
        var tooltips: [CGRect?] = []
        func state() -> ChartState? { (try? self.find("chart", pointed)).map(ChartState.of) }
        try picture(pointed, {
            _ = pointed.frame(0)
            pointed.painter.hoveredChart = try? self.find("chart", pointed)
            pointed.painter.chartPointer = CGPoint(x: 150, y: 90)
            _ = pointed.frame(0.1)
            tooltips.append(state()?.tooltip)
            state()?.applyInteractiveRange(0.4...0.9, dragging: false)
            _ = pointed.frame(0.2)
            tooltips.append(state()?.tooltip)
            _ = pointed.frame(2)
            tooltips.append(state()?.tooltip)
        }, last: 1)
        XCTAssertEqual(tooltips.count, 3)
        XCTAssertNotNil(tooltips.first ?? nil)
        XCTAssertNotNil(tooltips.dropFirst().first ?? nil)
        XCTAssertNotNil(tooltips.last ?? nil)
    }

    func testTheStepsOfATraceArePlacedPointsInOrder() {
        let t = Affine(a: 0.3, b: 1.1, c: -1.2, d: 0.4, tx: 17.13, ty: -4.9), corners = [CGPoint(x: 1.7, y: 2), CGPoint(x: 5, y: 3.3), CGPoint(x: 8.1, y: -1)]
        func placed(_ points: [CGPoint]) -> [Float] { points.flatMap { p in [t.apply(Double(p.x), Double(p.y))].flatMap { [Float($0.x), Float($0.y)] } } }
        XCTAssertEqual(ChartSteps(.line(corners), t).verbs, [0, 1, 1])
        XCTAssertEqual(ChartSteps(.line(corners), t).points, placed(corners))
        XCTAssertEqual(ChartSteps(.polygon(corners), t).verbs, [0, 1, 1, 4])
        let bars = ChartSteps(.bars([CGRect(x: 1, y: 2, width: 3, height: 4), CGRect(x: 5, y: 6, width: 1, height: 9)]), t)
        XCTAssertEqual(ChartSteps(.line([CGPoint(x: 3, y: 1e300), CGPoint(x: -1e300, y: 4)]), Affine()).points, [3, 0, 0, 4])
        XCTAssertEqual(bars.verbs, [0, 1, 1, 1, 4, 0, 1, 1, 1, 4])
        XCTAssertEqual(bars.points, placed([CGPoint(x: 1, y: 2), CGPoint(x: 4, y: 2), CGPoint(x: 4, y: 6), CGPoint(x: 1, y: 6),
                                            CGPoint(x: 5, y: 6), CGPoint(x: 6, y: 6), CGPoint(x: 6, y: 15), CGPoint(x: 5, y: 15)]))
    }
}

@testable import LoomDesktop
@testable import LoomRenderer
import LoomCore
import XCTest

final class LetterKeyframesTests: XCTestCase {
    private let size = CGSize(width: 120, height: 60)

    private func stage(_ content: String, state: String = "") throws -> PaintStage {
        try PaintStage("\(state)\nZStack(alignment: .topLeading) { \(content) }.fillWidth().fillHeight()", size)
    }

    private func find(_ id: String, in stage: PaintStage) throws -> Element {
        func find(_ e: Element) -> Element? { e.style.id == id ? e : e.children.lazy.compactMap(find).first }
        return try XCTUnwrap(find(stage.session.runtime.root))
    }

    private func look(_ stage: PaintStage, _ id: String = "t") throws -> Shown { stage.painter.shown(try find(id, in: stage)).look }

    private func line(_ keys: [Double], _ values: [Double], _ at: Double) -> Double {
        guard let next = keys.firstIndex(where: { $0 > at }), next > 0 else { return at < keys[0] ? values[0] : values[values.count - 1] }
        return values[next - 1] + (values[next] - values[next - 1]) * (at - keys[next - 1]) / (keys[next] - keys[next - 1])
    }

    private func list(_ values: [Double]) -> String { "[" + values.map { String($0) }.joined(separator: ", ") + "]" }

    func testATextTrackDrawsEveryStringInTheBoxOfTheTextAndEndsWithTheText() throws {
        func text(_ string: String, _ track: String = "") -> String {
            "Text(\"\(string)\").font(size: 20).color(\"#ff0000\").textAlign(.center).padding(4).frame(width: 90, height: 40)\(track).id(\"t\")"
        }
        let track = ".keyframes(text: [\"A\", \"Bg\", \"\", \"D\"], duration: 0.4, since: 1)"
        for (time, string) in [(1.0, "A"), (1.05, "A"), (1.15, "Bg"), (1.25, ""), (1.35, "D"), (1.5, "WWW")] {
            XCTAssertEqual(try stage(text("WWW", track)).shot(1, time), try stage(text(string)).shot(1, time), "\(string) at \(time)")
        }
        XCTAssertNotEqual(try stage(text("A")).shot(), try stage(text("Bg")).shot())
        let played = try stage(text("WWW", track))
        XCTAssertNotNil(played.frame(1.2))
        XCTAssertNil(played.frame(1.5))
        XCTAssertNil(try look(played).letters)
    }

    func testTimesAndRepeatsStepTheStrings() throws {
        let stage = try stage("Text(\"x\").keyframes(text: [\"A\", \"B\", \"C\"], times: [0, 0.5, 0.9], duration: 1, since: 1, repeat: true).id(\"t\")")
        for (time, string) in [(1.0, "A"), (1.49, "A"), (1.51, "B"), (1.89, "B"), (1.95, "C"), (2.1, "A"), (3.6, "B")] {
            XCTAssertNotNil(stage.frame(time))
            XCTAssertEqual(try look(stage).letters?.text, string, "\(time)")
        }
    }

    func testReducedMotionShowsThePlainText() throws {
        let stage = try stage("Text(\"x\").keyframes(text: [\"A\", \"B\"], duration: 1, since: 1).id(\"t\")")
        stage.painter.reducesMotion = true
        XCTAssertNil(stage.frame(1.2))
        XCTAssertNil(try look(stage).letters)
    }

    func testATimelineMovesItsSampledDescendantsAndCutsThemShort() throws {
        let keys = [0, 0.1, 0.3, 0.45, 0.7, 1.0], opacity = [0, 0.3, 1, 0.2, 0.9, 1], y = [0.0, 4, 8, 2, 6, 0]
        func unsmooth(_ y: Double) -> Double {
            if y <= 0 { return 0 }
            if y >= 1 { return 1 }
            let k = 1 - 2 * y
            return 0.5 - sin(atan2(k, (1 - k * k).squareRoot()) / 3)
        }
        let stage = try stage("""
            ZStack(alignment: .topLeading) {
                Text("").frame(width: 10, height: 10).opacity(0.25).keyframes(text: ["", "A", "B", "C", "D", ""], opacity: \(list(opacity)), y: \(list(y)), times: \(list(keys)), duration: 2, curve: "linear", since: 1, sampled: true).id("t")
                Rect().frame(width: 10, height: 10).keyframes(opacity: \(list(opacity)), times: \(list(keys)), duration: 2, curve: "linear", since: 1).id("free")
            }.frame(width: 100, height: 50).keyframes(sampled: true, timeline: line)
            """, state: "state line = [\"since\": 1, \"from\": 0, \"to\": 2, \"duration\": 2]")
        for time in [1.0, 1.3, 1.5] {
            XCTAssertNotNil(stage.frame(time))
            XCTAssertEqual(try look(stage).opacity, line(keys, opacity, (time - 1) / 2), accuracy: 1e-6)
            XCTAssertEqual(try look(stage).turn.y, line(keys, y, (time - 1) / 2), accuracy: 1e-6)
        }
        XCTAssertEqual(try look(stage).letters?.text, "A")
        let mapped = keys.map { unsmooth(($0 * 2 - 0.5) / 1.5) }
        stage.session.runtime.set("line", .record(["since": .double(1.5), "from": .double(0.5), "to": .double(2), "duration": .double(0.2),
                                                   "curve": .list([0.333333, 0, 0.666667, 1].map { .double($0) })]))
        for time in [1.5, 1.53, 1.6, 1.65, 1.69] {
            XCTAssertNotNil(stage.frame(time))
            let at = (time - 1.5) / 0.2
            XCTAssertEqual(try look(stage).opacity, line(mapped, opacity, at), accuracy: 1e-4, "\(time)")
            XCTAssertEqual(try look(stage).turn.y, line(mapped, y, at), accuracy: 1e-3, "\(time)")
            XCTAssertEqual(try look(stage, "free").opacity, line(keys, opacity, (time - 1) / 2), accuracy: 1e-6, "\(time)")
        }
        XCTAssertNotNil(stage.frame(1.8))
        XCTAssertNil(try look(stage).letters)
        XCTAssertEqual(try look(stage).opacity, 0.25, accuracy: 1e-6)
        stage.session.runtime.set("line", .record(["since": .double(2), "from": .double(0), "to": .double(2), "duration": .double(4)]))
        XCTAssertNotNil(stage.frame(2.5))
        XCTAssertNil(try look(stage).letters)
        XCTAssertNil(stage.frame(3.1))
    }

    func testATimelineLongerThanTheTrackKeepsItRunning() throws {
        let stage = try stage("""
            ZStack(alignment: .topLeading) {
                Text("").frame(width: 10, height: 10).keyframes(text: ["A", "B"], opacity: [0, 1], duration: 1, curve: "linear", since: 1, sampled: true).id("t")
            }.keyframes(sampled: true, timeline: ["since": 1, "from": 0, "to": 1, "duration": 4])
            """)
        XCTAssertNotNil(stage.frame(1))
        XCTAssertNotNil(stage.frame(4))
        XCTAssertEqual(try look(stage).opacity, 0.75, accuracy: 1e-6)
        XCTAssertEqual(try look(stage).letters?.text, "B")
        XCTAssertNil(stage.frame(5.1))
    }

    func testCopiesDrawWhatSeparateTextsDraw() throws {
        let keys = [0, 0.2, 0.5, 0.8, 1.0], y = [10.0, 4, 6, 9, 10], spacing = [0.0, 6, 4, 2, 0], counts = [0.0, 4, 3, 2, 0], alpha = [0.0, 1, 0.8, 0.5, 0]
        let weights: [[Double]] = [[0.8], [0.8], [0.8, 0], [0.8, 0.9, 0], [0.8, 1.1, 0.3, 0]], strings = ["", "A", "B", "C", ""]
        let copies = "copies: [\"count\": 3, \"spacing\": \(list(spacing)), \"counts\": \(list(counts)), \"alpha\": \(list(alpha)), \"weights\": [\(weights.map(list).joined(separator: ", "))], \"color\": \"secondary\"]"
        func text(_ string: String, _ style: String) -> String { "Text(\"\(string)\").font(size: 20).frame(width: 40, height: 30)\(style)" }
        let track = "text: [\(strings.map { "\"\($0)\"" }.joined(separator: ", "))], y: \(list(y)), opacity: \(list(alpha.map { $0 * 0.8 })), times: \(list(keys)), duration: 1, curve: \"linear\", since: 1"
        let smear = text("", ".offset(y: 10).opacity(0).keyframes(\(track), sampled: true, \(copies)).id(\"t\")")
        for at in [0.1, 0.25, 0.4, 0.65, 0.9] {
            let shown = try stage(smear)
            _ = shown.frame(1 + at)
            let letters = try XCTUnwrap(try look(shown).letters)
            XCTAssertEqual(letters.text, strings[keys.lastIndex { $0 <= at }!])
            XCTAssertEqual(try look(shown).turn.y, line(keys, y, at), accuracy: 1e-6)
            XCTAssertEqual(letters.opacity, line(keys, alpha.map { $0 * 0.8 }, at), accuracy: 1e-6)
            XCTAssertEqual(letters.copies.count, 2)
            for (index, copy) in letters.copies.enumerated() {
                let offsets = keys.indices.map { counts[$0] > 1 ? -spacing[$0] * min(1, Double(index + 1) / (counts[$0] - 1)) : 0 }
                let fades = keys.indices.map { Int(counts[$0]) > index + 1 ? alpha[$0] * weights[Int(counts[$0])][index + 1] : 0 }
                XCTAssertEqual(copy.offset, line(keys, offsets, at), accuracy: 1e-6)
                XCTAssertEqual(copy.opacity, min(1, line(keys, fades, at)), accuracy: 1e-6)
            }
            let parts = [(0.0, letters.opacity, "")] + letters.copies.map { ($0.offset, $0.opacity, ".color(.secondary)") }
            let apart = parts.map { text(letters.text, "\($0.2).offset(y: \(line(keys, y, at) + $0.0)).opacity(\($0.1))") }.joined(separator: "\n")
            XCTAssertEqual(try stage(smear).shot(1 + at), try stage(apart).shot(), "\(at)")
        }
        let plain = try stage(text("", ".opacity(0).keyframes(\(track), \(copies)).id(\"t\")"))
        _ = plain.frame(1.25)
        XCTAssertEqual(try look(plain).letters?.copies.count, 0)
    }

    func testAFallDrawsItsLettersAndLeavesNothing() throws {
        let fall = "[\"spans\": [[0.1, 0.5]], \"step\": 0.015, \"start\": 0.1, \"duration\": 0.5, \"travel\": 30, \"limit\": 13.8, \"line\": 15, \"scale\": 0.04, \"enter\": 0.4, \"head\": 0.8, \"path\": [1.9, 0.9], \"speed\": [5.7, 1.8], \"above\": 1, \"first\": 2, \"per\": 1.2, \"most\": 14, \"tick\": 0.045, \"firstTick\": 2, \"glyphs\": [\"A\", \"B\", \"C\", \"D\", \"E\", \"F\", \"G\", \"H\", \"I\", \"J\"], \"length\": 1, \"base\": 12]"
        let source = "Text(\"\").font(size: 20).frame(width: 40, height: 30).offset(y: 12).opacity(0).keyframes(fall: \(fall), duration: 1, curve: \"linear\", since: 1, sampled: true, copies: [\"weights\": [[0.8], [0.8], [0.8, 0.4], [0.8, 0.6, 0.3]], \"color\": \"secondary\"]).id(\"t\")"
        let empty = try stage("").shot()
        XCTAssertNotEqual(try stage(source).shot(1.4), empty)
        XCTAssertEqual(try stage(source).shot(1.7), empty)
        XCTAssertEqual(try stage(source).shot(1.4, 2.5), empty)
    }
}

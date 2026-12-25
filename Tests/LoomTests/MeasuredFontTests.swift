#if canImport(AppKit) && canImport(CoreText)
import XCTest
@testable import LoomCore

final class MeasuredFontTests: XCTestCase {
    private final class Fonts: LoomTextFontProvider {
        var family = "Georgia"

        func loomTextFont(style: String, weight: String?, size: CGFloat?) -> LoomFont? {
            guard style == "title" else { return nil }
            return LoomFont.named(family, size: size ?? 17)
        }
    }

    private typealias Question = (_ source: Value, _ font: Value, _ fonts: LoomTextFontProvider?) -> Value

    private let questions: [(name: String, ask: Question)] = [
        ("measure", { LoomTextMeasure.value(LoomTextMeasure.measure($0, font: $1, maxWidth: nil, lineLimit: nil, fonts: $2)) }),
        ("wrapped", { LoomTextMeasure.value(LoomTextMeasure.measure($0, font: $1, maxWidth: .int(60), lineLimit: nil, fonts: $2)) }),
        ("cut", { LoomTextMeasure.value(LoomTextMeasure.measure($0, font: $1, maxWidth: .int(60), lineLimit: .int(1), exact: true, fonts: $2)) }),
        ("drawing", { LoomTextMeasure.drawingSize($0.text, font: $1, fonts: $2) }),
        ("container", { LoomTextMeasure.containerSize($0.text, font: $1, fonts: $2) }),
        ("wrapped container", { LoomTextMeasure.containerValue($0.text, font: $1, maxWidth: .int(60), fonts: $2) }),
        ("frames", { LoomTextMeasure.frameValues($0, font: $1, maxWidth: .int(60), lineLimit: .int(2), fonts: $2) }),
    ]

    private let sources: [Value] = [
        "Telegram Desktop", "Привет, **мир** и другие", "", 12, [], [["text": "12"], ["text": " files", "size": 20]], ["plain", ["text": " styled", "style": "title"]],
    ]

    private let fonts: [Value] = [
        .null, 13, 13.0, 13.5, 500, "15", true, .double(.nan), .double(.infinity), [], [:],
        ["size": 13], ["size": 13.0], ["size": "13"], ["size": .null], ["size": 0], ["size": .double(.nan)], ["size": 13, "color": "accent"],
        ["size": 13, "weight": "bold"], ["weight": "bold"], ["size": 13, "weight": 700], ["size": 13, "design": "monospaced"], ["size": 13, "design": "default"],
        ["size": 13, "monospaced": true], ["size": 13, "digits": true], ["size": 13, "digits": false], ["size": 13, "features": ["tnum"]], ["size": 13, "features": ["bad tag"]],
        ["size": 13, "name": "Menlo-Regular"], ["size": 13, "kern": 2], ["size": 13, "kern": .double(.nan)], ["size": 13, "truncation": "middle"], ["size": 13, "truncation": "end"],
        ["size": 13, "markdown": "bold"], ["style": "title"], ["style": "title", "size": 13], ["style": "title", "weight": "bold"], ["style": "body", "size": 13], ["style": "", "size": 13], ["style": .null, "size": 13],
    ]

    override func tearDown() {
        LoomTextMeasure.setHostFont(nil)
        super.tearDown()
    }

    func testRememberedAnswersAreThoseOfANewMeasurement() {
        for provider in [Fonts(), nil] {
            for source in sources {
                for (name, ask) in questions {
                    let measured = fonts.map { font -> Value in
                        LoomTextMeasure.setHostFont(nil)
                        return ask(source, font, provider)
                    }
                    LoomTextMeasure.setHostFont(nil)
                    for _ in 0..<2 {
                        XCTAssertEqual(fonts.map { ask(source, $0, provider) }, measured, "\(name) of \(source)")
                    }
                }
            }
        }
    }

    func testANamedStyleIsMeasuredAgainWhenItsFontChanges() {
        let provider = Fonts()
        for (name, ask) in questions {
            provider.family = "Georgia"
            let first = ask("ill", ["style": "title"], provider)
            provider.family = "Menlo"
            let second = ask("ill", ["style": "title"], provider)
            XCTAssertNotEqual(first, second, name)
            LoomTextMeasure.setHostFont(nil)
            XCTAssertEqual(ask("ill", ["style": "title"], provider), second, name)
        }
    }

    func testAFontThatIsNotANumberIsFoundAgain() {
        for font: Value in [.double(.nan), ["size": .double(.nan), "kern": .double(.nan)]] {
            _ = LoomTextMeasure.measure("ill", font: font, maxWidth: nil, lineLimit: nil)
            let key = LoomTextMeasure.MeasureKey(text: "ill", font: KConstant(value: font), width: LoomTextMeasure.width(nil), lineLimit: 0, exact: false)
            XCTAssertNotNil(LoomTextMeasure.sizes[key])
        }
    }
}
#endif

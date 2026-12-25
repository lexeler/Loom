import Foundation
@testable import LoomCore
import XCTest

final class LocaleTextTests: XCTestCase {
    private let locales: [Locale] = {
        let every = Locale.availableIdentifiers.sorted()
        let picked = stride(from: 0, to: every.count, by: 9).map { every[$0] }
        let special = ["en_US", "ru_RU", "de_CH", "es_ES", "pl_PL", "pt_PT", "hi_IN", "ne_NP", "ar_EG", "fa_IR", "my_MM", "sv_SE", "he_IL", "ee_GH", "ja_JP", "ar_EG@numbers=latn", "th_TH@numbers=thai", "xx"]
        return (picked + special).map(Locale.init(identifier:))
    }()

    func testWholeNumbersReadAsTheSystemWritesThem() {
        let sizes = [0, 1, 9, 10, 99, 100, 999, 1_000, 1_001, 9_999, 10_000, 99_999, 100_000, 1_234_567, 98_765_432_109, 1 << 53]
        for locale in locales {
            for value in sizes + sizes.map({ -$0 }) {
                guard let text = LoomFormatters.formatInteger(value, locale: locale) else { continue }
                let system = LoomFormatters.formatNumber(NSNumber(value: Int64(value)), locale: locale, currencyCode: nil, maxFractionDigits: nil)
                XCTAssertEqual(text, system, "\(locale.identifier) \(value)")
            }
        }
        for name in ["en_US", "ru_RU", "de_CH", "es_ES", "hi_IN", "ar_EG", "fa_IR", "ja_JP"] {
            XCTAssertNotNil(LoomFormatters.formatInteger(1, locale: Locale(identifier: name)), name)
        }
    }

    func testOnlyWholeNumbersTakeTheShortWay() {
        XCTAssertEqual(LoomFormatters.wholeNumber(.int(1 << 53)), 1 << 53)
        XCTAssertNil(LoomFormatters.wholeNumber(.int(1 << 53 + 1)))
        XCTAssertNil(LoomFormatters.wholeNumber(.int(.min)))
        XCTAssertEqual(LoomFormatters.wholeNumber(.double(-12)), -12)
        XCTAssertEqual(LoomFormatters.wholeNumber(.double(0)), 0)
        XCTAssertNil(LoomFormatters.wholeNumber(.double(-0.0)))
        XCTAssertNil(LoomFormatters.wholeNumber(.double(0.5)))
        XCTAssertNil(LoomFormatters.wholeNumber(.double(1e16)))
        XCTAssertNil(LoomFormatters.wholeNumber(.double(.nan)))
        XCTAssertNil(LoomFormatters.wholeNumber(.string("1")))
    }

    func testDurationsReadAsTheSystemWritesThem() {
        let seconds: [Double] = [0, 0.9, 1, 59.99, 60, 61, 3_599, 3_600, 3_601, 3_629, 3_630, 3_659, 3_660, 3_689, 3_690, 7_199, 7_229, 45_296, 86_309, 86_310, 86_369, 86_370, 86_399, 86_400, 90_000]
        for locale in locales {
            for value in seconds {
                XCTAssertEqual(LoomFormatters.formatDuration(value, locale: locale), LoomFormatters.systemDuration(value, locale: locale), "\(locale.identifier) \(value)")
            }
        }
        let english = Locale(identifier: "en_US")
        for value in stride(from: 0, to: 90_000, by: 7) {
            XCTAssertEqual(LoomFormatters.formatDuration(Double(value), locale: english), LoomFormatters.systemDuration(Double(value), locale: english), "\(value)")
        }
    }

    func testFileSizesReadAsTheSystemWritesThem() {
        let powers = [1, 1e3, 1e6, 1e9, 1e12, 1e15]
        let counts: [Double] = [0, 0.04, 1, 1.05, 1.15, 1.25, 1.3, 1.46, 1.54, 2, 5, 21, 99.94, 99.95, 999, 999.4, 1_234.5]
        for locale in locales {
            for _ in 0..<2 {
                for (exponent, power) in powers.enumerated() {
                    for count in counts where exponent == powers.count - 1 || (count * 10).rounded(.toNearestOrEven) < 10_000 {
                        let value = count * power
                        guard value == 0 || value >= power else { continue }
                        let shown = exponent > 0 && value == 0 ? 0 : exponent
                        XCTAssertEqual(LoomFormatters.formatFileSize(value, locale: locale), LoomFormatters.systemFileSize(value / powers[shown], exponent: shown, locale: locale), "\(locale.identifier) \(value)")
                    }
                }
            }
        }
    }

    func testRoundedFileSizesShareOneTextAndTiesAskTheSystem() {
        var texts = LocaleFileSizeText(), asked = 0
        func text(_ count: Double, _ exponent: Int = 2) -> String? {
            texts.text(count, exponent: exponent) {
                asked += 1
                return "\(asked)"
            }
        }
        XCTAssertEqual(text(1.31), "1")
        XCTAssertEqual(text(1.34), "1")
        XCTAssertEqual(text(1.31, 3), "2")
        XCTAssertEqual(text(1.25), "3")
        XCTAssertEqual(text(1.25), "4")
        XCTAssertEqual(text(1.46), "5")
        XCTAssertEqual(text(1.54), "6")
        for tenths in 0..<600 { _ = text(Double(tenths) / 10) }
        XCTAssertEqual(text(59.9), "\(asked)")
    }
}

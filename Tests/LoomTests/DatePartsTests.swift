import XCTest
@testable import LoomCore

final class DatePartsTests: XCTestCase {
    private final class Host: LoomEnvironment {
        let loomTimeZone: TimeZone

        init(_ zone: TimeZone) { loomTimeZone = zone }

        func localized(_ key: String) -> String { key }
    }

    private func fields(_ date: Date, _ calendar: Calendar) -> [String: Value] {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second, .weekday], from: date)
        return ["year": .int(c.year ?? 0), "month": .int(c.month ?? 0), "day": .int(c.day ?? 0), "hour": .int(c.hour ?? 0), "minute": .int(c.minute ?? 0),
                "second": .int(c.second ?? 0), "weekday": .int(c.weekday ?? 0), "tzOffset": .int(calendar.timeZone.secondsFromGMT(for: date))]
    }

    private func check(_ instants: [Double], in zone: TimeZone, line: UInt = #line) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let host = Host(zone)
        for seconds in instants {
            let date = Date(timeIntervalSince1970: seconds)
            var expected = fields(date, calendar)
            expected["dayOfYear"] = .int(calendar.ordinality(of: .day, in: .year, for: date) ?? 0)
            XCTAssertEqual(VM.call(.dateParts, [.double(seconds)], host), .record(LoomRecord(expected)), "\(seconds) in \(zone.identifier)", line: line)
        }
    }

    func testDaysAroundTheCalendarReformAndTheEdgesMatchTheCalendar() throws {
        let days = Array(-141_800 ... -140_600) + Array(-800 ... 800) + Array(46_000 ... 48_000)
        let edges: [Double] = [-62_135_596_800, -12_219_292_801, -12_219_292_800, -12_212_553_601, -12_212_553_600, -0.5, -1e-7, 0, 253_402_300_799]
        for offset in [0, 50_400, -43_200] {
            let zone = try XCTUnwrap(TimeZone(secondsFromGMT: offset))
            check(days.map { Double($0) * 86_400 - 1 }, in: zone)
            check(days.map { Double($0) * 86_400 + 43_199.75 }, in: zone)
            check(edges, in: zone)
        }
    }

    func testRandomDatesInEveryTimeZoneMatchTheCalendar() throws {
        var bits: UInt64 = 1
        func random(_ range: ClosedRange<Double>) -> Double {
            bits = bits &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return range.lowerBound + Double((bits ^ bits >> 29) >> 11) / 9_007_199_254_740_992 * (range.upperBound - range.lowerBound)
        }
        let ranges: [ClosedRange<Double>] = [-12_220_000_000 ... 253_402_300_799, -3_000_000_000 ... 4_000_000_000, 1_600_000_000 ... 1_900_000_000]
        for name in TimeZone.knownTimeZoneIdentifiers {
            let zone = try XCTUnwrap(TimeZone(identifier: name))
            for range in ranges {
                check((0 ..< 12).map { _ in random(range) }, in: zone)
            }
        }
    }

    func testTimeDatePartsMatchesTheCalendar() throws {
        for (utc, zone) in [(true, LoomDate.utc), (false, TimeZone.current)] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            for step in -4_000 ... 4_000 {
                let seconds = Double(step) * 86_399.25 * 47
                let made = LoomLibraries.standard.callPure("time.dateParts", [.double(seconds), .bool(utc)])
                XCTAssertEqual(made, .record(LoomRecord(fields(Date(timeIntervalSince1970: seconds), calendar))), "\(seconds)")
            }
        }
    }
}

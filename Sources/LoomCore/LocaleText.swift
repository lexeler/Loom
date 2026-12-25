import Foundation

struct LocaleIntegerText {
    static let largest = 1 << 53

    private let digits: [UInt8]
    private let width: Int
    private let minus: [UInt8]
    private let separator: [UInt8]
    private let firstGroup: Int
    private let nextGroup: Int
    private let groupedCount: Int

    init?(_ formatter: NumberFormatter) {
        func system(_ value: Int) -> String { formatter.string(from: NSNumber(value: Int64(value))) ?? "" }
        let shown = (0...9).map(system), negative = system(-1)
        guard shown.allSatisfy({ $0.count == 1 && $0.utf8.count == shown[0].utf8.count }), negative.hasSuffix(shown[1]) else { return nil }
        digits = Array(shown.joined().utf8)
        width = shown[0].utf8.count
        minus = Array(negative.dropLast().utf8)
        let group = formatter.groupingSize, further = formatter.secondaryGroupingSize
        firstGroup = group
        nextGroup = further > 0 ? further : group
        let samples = [1_000, 10_000, 100_000, 1_000_000]
        let mark = formatter.groupingSeparator ?? ""
        let grouped = group > 0 && !mark.isEmpty ? samples.first { system($0).contains(mark) } : nil
        separator = Array(mark.utf8)
        groupedCount = grouped.map { String($0).utf8.count } ?? .max
        let checks = samples + [12, 999, 1_234, 98_765, 123_456, 7_654_321, 12_345_678_901, Self.largest]
        guard checks.allSatisfy({ text($0) == system($0) && text(-$0) == system(-$0) }) else { return nil }
    }

    func text(_ value: Int) -> String {
        var rest = value.magnitude, count = 1
        while rest >= 10 {
            rest /= 10
            count += 1
        }
        let isGrouped = count >= groupedCount
        var bytes = [UInt8](repeating: 0, count: (value < 0 ? minus.count : 0) + count * width + (isGrouped ? (1 + (count - 1 - firstGroup) / nextGroup) * separator.count : 0))
        var end = bytes.count
        rest = value.magnitude
        for place in 0..<count {
            if isGrouped, place >= firstGroup, (place - firstGroup) % nextGroup == 0 {
                end -= separator.count
                for index in separator.indices { bytes[end + index] = separator[index] }
            }
            end -= width
            let digit = Int(rest % 10) * width
            for index in 0..<width { bytes[end + index] = digits[digit + index] }
            rest /= 10
        }
        for index in 0..<end { bytes[index] = minus[index] }
        return String(decoding: bytes, as: UTF8.self)
    }
}

struct LocaleDurationText {
    private typealias Part = (unit: Int, count: Int)

    private static let lengths = [3_600, 60, 1]
    private var pieces = [String?](repeating: nil, count: 180)
    private let joiners: [String?]

    init(_ system: (Double) -> String?) {
        joiners = [(0, 1), (0, 2), (1, 2)].map { large, small in
            let long = Double(Self.lengths[large]), short = Double(Self.lengths[small])
            guard let first = system(long), let last = system(short), let both = system(long + short),
                  both.count >= first.count + last.count, both.hasPrefix(first), both.hasSuffix(last) else { return nil }
            return String(both.dropFirst(first.count).dropLast(last.count))
        }
    }

    mutating func text(_ seconds: Double, _ system: (Double) -> String?) -> String? {
        guard seconds >= 0, seconds < 86_370 else { return system(seconds) }
        var whole = Int(seconds)
        if whole >= 3_600, whole % 3_600 >= 60 { whole = (whole + 30) / 60 * 60 }
        let hours = Part(0, whole / 3_600), minutes = Part(1, whole / 60 % 60), rest = Part(2, whole % 60)
        guard hours.count > 0 else { return minutes.count > 0 ? joined(minutes, rest, system) : piece(rest, system) }
        return joined(hours, minutes.count > 0 ? minutes : rest, system)
    }

    private mutating func joined(_ large: Part, _ small: Part, _ system: (Double) -> String?) -> String? {
        guard small.count > 0 else { return piece(large, system) }
        guard let joiner = joiners[large.unit + small.unit - 1] else {
            return system(Double(large.count * Self.lengths[large.unit] + small.count * Self.lengths[small.unit]))
        }
        guard let first = piece(large, system), let last = piece(small, system) else { return nil }
        return first + joiner + last
    }

    private mutating func piece(_ part: Part, _ system: (Double) -> String?) -> String? {
        let place = part.unit * 60 + part.count
        if let known = pieces[place] { return known }
        let made = system(Double(part.count * Self.lengths[part.unit]))
        pieces[place] = made
        return made
    }
}

struct LocaleFileSizeText {
    private struct Key: Hashable {
        let exponent: Int
        let whole: Int
        let tenths: Int
    }

    private static let limit = 512
    private var known: [Key: String] = [:]

    mutating func text(_ count: Double, exponent: Int, _ system: () -> String?) -> String? {
        let tenths = count * 10, nearest = tenths.rounded()
        guard abs(tenths - nearest) < 0.499_999, nearest < 1e9 else { return system() }
        let key = Key(exponent: exponent, whole: Int(count.rounded()), tenths: Int(nearest))
        if let text = known[key] { return text }
        guard let made = system() else { return nil }
        if known.count >= Self.limit { known.removeAll(keepingCapacity: true) }
        known[key] = made
        return made
    }
}

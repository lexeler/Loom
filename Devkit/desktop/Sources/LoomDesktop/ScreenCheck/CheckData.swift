#if LOOM_CAPTURE
import Foundation
import LoomCore
import LoomRenderer

enum CheckData {
    static let many = 20_000
    static let manyBuilt = 200

    private struct Random {
        var seed: UInt64 = 0x5EED

        mutating func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(max(1, bound)))
        }
    }

    static func state(_ name: String, document: Document, mock: [String: Value], many: Int = CheckData.many) -> (state: [String: Value], rows: Int) {
        var state = mock, rows = 0, random = Random()
        for slot in document.state {
            let value = mock[slot.name] ?? slot.initial
            guard name != "mock" else {
                walk(value) { rows = max(rows, $0.count) }
                continue
            }
            let count = name == "none" ? 0 : name == "one" ? 1 : many
            var found = false
            walk(value) { _ in found = true }
            if found {
                state[slot.name] = resize(value, to: count, &random)
                rows = count
            }
        }
        return (state, rows)
    }

    private static func walk(_ value: Value, _ list: ([Value]) -> Void) {
        switch value {
        case let .list(items): if isRows(items) { list(items) }
        case let .record(fields): for (_, field) in fields { walk(field, list) }
        default: break
        }
    }

    private static func isRows(_ items: [Value]) -> Bool {
        !items.isEmpty && items.allSatisfy { if case .record = $0 { true } else { false } }
    }

    private static func resize(_ value: Value, to count: Int, _ random: inout Random) -> Value {
        switch value {
        case let .list(items):
            guard isRows(items) else { return value }
            var made: [Value] = []
            made.reserveCapacity(count)
            for index in 0..<count { made.append(row(items[index % items.count], index, repeats: index >= items.count, &random)) }
            return .list(made)
        case let .record(fields):
            var changed: [String: Value] = [:]
            for (key, field) in fields { changed[key] = resize(field, to: count, &random) }
            return .record(changed)
        default:
            return value
        }
    }

    private static func row(_ template: Value, _ index: Int, repeats: Bool, _ random: inout Random) -> Value {
        guard repeats, case let .record(record) = template else { return template }
        var fields: [String: Value] = [:]
        for (key, field) in record {
            switch field {
            case let .string(text) where key == "id": fields[key] = .string("\(text)-\(index)")
            case .int where key == "id": fields[key] = .int(1_000_000 + index)
            case let .string(text) where text.contains(" "): fields[key] = .string(Array(repeating: text, count: 1 + random.next(3)).joined(separator: " "))
            default: fields[key] = field
            }
        }
        return .record(fields)
    }
}
#endif

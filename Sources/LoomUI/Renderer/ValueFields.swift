import LoomCore

extension Value {
    public var fields: [String: Value]? {
        guard case let .record(record) = self else { return nil }
        return Dictionary(uniqueKeysWithValues: record.map { ($0.key, $0.value) })
    }

    public static func record(_ fields: [String: Value]) -> Value { .record(LoomRecord(fields)) }
}

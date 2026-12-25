import Foundation
import LoomCore

public final class LoomJournal {
    public let diagnostics = LoomDiagnostics()
    private var storage: [LoomDiagnostics.Entry] = []
    private let lock = NSLock()
    private let limit: Int
    private var discarded = 0

    public init(limit: Int = 20_000, onChange: (() -> Void)? = nil) {
        self.limit = max(1, limit)
        diagnostics.onEntry = { [weak self] entry in
            self?.append(entry)
            onChange?()
        }
    }

    private func append(_ entry: LoomDiagnostics.Entry) {
        lock.lock()
        if storage.count == limit {
            let removed = max(1, limit / 4)
            discarded += removed
            storage.removeFirst(removed)
        }
        storage.append(entry)
        lock.unlock()
    }

    public var entries: [LoomDiagnostics.Entry] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func tail(_ count: Int) -> (firstSequence: Int, entries: ArraySlice<LoomDiagnostics.Entry>) {
        lock.lock()
        defer { lock.unlock() }
        let entries = storage.suffix(count)
        return (discarded + entries.startIndex, entries)
    }

    public var json: [String: Any] {
        lock.lock()
        let entries = storage
        let discarded = self.discarded
        lock.unlock()
        return ["version": 1, "discarded": discarded, "entries": entries.enumerated().map { index, entry in
            var value: [String: Any] = ["sequence": index + discarded, "kind": entry.kind, "name": entry.name]
            if let arguments = entry.arguments { value["arguments"] = arguments.map(\.json) }
            if let result = entry.value { value["value"] = result.json }
            if let previous = entry.previous { value["previous"] = previous.json }
            if let duration = entry.durationMs { value["durationMs"] = duration }
            return value
        }]
    }

    public func write(to output: URL) throws {
        try JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
            .write(to: output, options: output.deletingLastPathComponent().allowsAtomicWrites ? .atomic : [])
    }
}

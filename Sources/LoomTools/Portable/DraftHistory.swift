import Foundation
import LoomUI

public final class LoomDraftHistory {
    private struct Entry {
        var history: LoomOverrideHistory
        let initial: String

        var source: String { history.version(history.current)?.source ?? initial }
        var bytes: Int { history.versions.reduce(initial.utf8.count) { $0 + $1.source.utf8.count } }
    }

    private let lock = NSLock()
    private var entries = [URL: Entry]()
    private var order = [URL]()

    public init() {}

    public func remove(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        order.removeAll { $0 == url }
        entries[url] = nil
    }

    private func entry(_ url: URL, original: String) -> Entry {
        lock.lock()
        defer { lock.unlock() }
        if let existing = entries[url], existing.source.utf8.elementsEqual(original.utf8) { return existing }
        return Entry(history: LoomOverrideHistory(id: url.deletingPathExtension().lastPathComponent, created: Date()), initial: original)
    }

    public func report(_ url: URL, original: Data) -> [String: Any] {
        entry(url, original: String(decoding: original, as: UTF8.self)).history.report
    }

    private func move(_ method: String, _ params: [String: String]) -> LoomOverrideHistory.Move? {
        let steps = Int(params["steps"] ?? "") ?? 1
        switch method {
        case "skin_undo": return .undo(steps)
        case "skin_redo": return .redo(steps)
        case "skin_goto": return .goto(Int(params["version"] ?? "") ?? -1)
        default: return nil
        }
    }

    public func restore(_ url: URL, original: Data, method: String, params: [String: String], probe: (String, String) -> Void = { _, _ in }) throws -> Data? {
        guard let move = move(method, params) else { return nil }
        let prior = entry(url, original: String(decoding: original, as: UTF8.self))
        let target = try prior.history.target(move)
        if let change = prior.history.version(max(target, prior.history.current)) {
            if change.request == "skin_override" { probe("component", change.summary) }
            if change.request == "skin_add_screen" { probe("screen", change.summary) }
        }
        return Data((prior.history.version(target)?.source ?? prior.initial).utf8)
    }

    public func save(_ url: URL, original: Data?, candidate: Data, method: String, params: [String: String], write: () throws -> Void) throws -> [String: Any] {
        let source = String(decoding: candidate, as: UTF8.self)
        var next = original.map { entry(url, original: String(decoding: $0, as: UTF8.self)) }
            ?? Entry(history: LoomOverrideHistory(id: url.deletingPathExtension().lastPathComponent, created: Date()), initial: source)
        if let move = move(method, params) {
            next.history.current = try next.history.target(move)
            guard next.source.utf8.elementsEqual(source.utf8) else { throw LoomToolError("Draft history changed during validation") }
        } else if original != nil && !next.source.utf8.elementsEqual(source.utf8) {
            let title = params["component"] ?? params["screen"] ?? "tokens"
            next.history.append(request: method, summary: title, source: source, date: Date(), base: nil, baseSource: "", diff: "")
            while next.history.versions.count > 1 && next.bytes > LoomOverrideHistory.maxBytes { next.history.versions.removeFirst() }
        }
        try write()
        lock.lock()
        defer { lock.unlock() }
        order.removeAll { $0 == url }
        order.append(url)
        entries[url] = next
        while order.count > 1 && (order.count > 32 || entries.values.reduce(0, { $0 + $1.bytes }) > 32 << 20) {
            entries[order.removeFirst()] = nil
        }
        return next.history.cursor
    }
}

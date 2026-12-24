import Foundation
import LoomCore

public final class LoomOverrideReconciler {
    public typealias Outcome = LoomOverrideOutcome
    public static let maxOverrides = LoomOverrideReconciliationPolicy.maxOverrides
    public static let sourceUnavailable = LoomOverrideReconciliationPolicy.sourceUnavailable

    public let resolver: LoomScreenResolver
    public var baseSource: (String) -> String?
    public var bundledDocument: (String) -> Document?
    public var now: () -> Date = Date.init

    public init(resolver: LoomScreenResolver, baseSource: @escaping (String) -> String?, bundledDocument: @escaping (String) -> Document?) {
        self.resolver = resolver
        self.baseSource = baseSource
        self.bundledDocument = bundledDocument
    }

    public func overrideIDs() -> [String] {
        guard let directory = resolver.directory else { return [] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        let ids = names.filter { $0.hasSuffix(".loom") && !LoomOverrideFileRules.isTemplate($0) && $0 != "components.loom" }
            .map { String($0.dropLast(".loom".count)) }
            .filter { LoomScreenResolver.isValidScreenId($0) }
        return Array(ids.sorted().prefix(LoomOverrideReconciler.maxOverrides))
    }

    public func needsWork(id: String) -> Bool {
        guard resolver.tracksVersions, let current = resolver.currentBase(id: id), !resolver.isLocked(id), let directory = resolver.directory,
              let data = try? resolver.readSource(directory.appendingPathComponent(id + ".loom")) else { return false }
        let policy = LoomOverrideReconciliationPolicy(stored: resolver.record(id: id), hash: LoomOverrideRecord.sha256(data))
        return policy.outcome(for: current) == nil
    }

    public func staleIDs(_ ids: Set<String>? = nil) -> [String] {
        overrideIDs().filter { (ids?.contains($0) ?? true) && needsWork(id: $0) }
    }

    @discardableResult
    public func reconcile(ids: Set<String>? = nil) -> [String: Outcome] {
        var outcomes: [String: Outcome] = [:]
        for id in overrideIDs() where ids?.contains(id) ?? true {
            outcomes[id] = reconcile(id: id)
        }
        return outcomes
    }

    public func reconcile(id: String) -> Outcome {
        guard resolver.tracksVersions, let current = resolver.currentBase(id: id) else { return .skipped("versions are not tracked") }
        guard !resolver.isLocked(id) else { return .skipped("locked screen") }
        guard let directory = resolver.directory else { return .skipped("no override folder") }
        let url = directory.appendingPathComponent(id + ".loom")
        guard let data = try? resolver.readSource(url) else { return .skipped("no readable change") }
        guard resolver.rejection(of: url, data: data) == nil else { return .skipped("the change is not signed") }
        guard let text = String(data: data, encoding: .utf8) else { return .skipped("the change is not UTF-8") }
        let policy = LoomOverrideReconciliationPolicy(stored: resolver.record(id: id), hash: LoomOverrideRecord.sha256(data))
        if let outcome = policy.outcome(for: current) { return outcome }
        func pending(_ reason: String) -> Outcome {
            if let next = policy.pendingRecord(id: id, reason: reason, at: now()) {
                try? resolver.writeRecord(next)
            }
            return .pending(reason)
        }
        guard let newBase = baseSource(id) else { return pending(Self.sourceUnavailable) }
        let bundled = bundledDocument(id)
        guard bundled != nil || resolver.isModule(id) else { return pending("this app has no screen \(id)") }
        let candidate: String
        switch policy.candidate(text: text, newBase: newBase) {
        case let .apply(source): candidate = source
        case let .pending(reason): return pending(reason)
        }
        if let problem = bundled.map({ resolver.validate(id: id, source: candidate, bundled: $0) }) ?? resolver.validateModule(id: id, source: candidate) {
            return pending("the merged screen fails the checks: \(problem)")
        }
        do {
            try resolver.writeOverride(id: id, source: candidate, baseSource: newBase, state: .reapplied)
        } catch {
            return pending("can't save the merged screen: \(error)")
        }
        return .reapplied
    }

    public func records() -> [LoomOverrideRecord] {
        overrideIDs().compactMap { resolver.record(id: $0) }
    }

    public func pending() -> [LoomOverrideRecord] {
        records().filter { $0.state == .pending }
    }

    public func previousSource(id: String) -> String? {
        guard let directory = resolver.directory, LoomScreenResolver.isValidScreenId(id),
              let data = try? resolver.readSource(directory.appendingPathComponent(id + ".loom")) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func markRedoRequested(id: String) {
        guard var record = resolver.record(id: id), record.state == .pending else { return }
        let date = now()
        record.redoRequested = date
        record.attempts += 1
        record.updated = date
        try? resolver.writeRecord(record)
    }

    public func markFailed(id: String, reason: String) throws {
        guard var record = resolver.record(id: id) else { throw LoomOverrideError("\(id) has no change waiting to be redone") }
        guard record.state == .pending || record.state == .failed else {
            throw LoomOverrideError("\(id) is \(record.state.rawValue), not waiting to be redone")
        }
        record.state = .failed
        record.reason = LoomOverrideRecord.bounded(reason.isEmpty ? "the redo did not succeed" : reason, LoomOverrideRecord.maxReason)
        record.updated = now()
        try resolver.writeRecord(record)
    }

    public func retry(id: String) throws {
        guard var record = resolver.record(id: id), record.state == .failed else { throw LoomOverrideError("\(id) has no failed change to retry") }
        record.state = .pending
        record.redoRequested = nil
        record.updated = now()
        try resolver.writeRecord(record)
    }
}

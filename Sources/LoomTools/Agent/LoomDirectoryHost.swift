import Foundation
import LoomAssetClient
import LoomAssetWire
import LoomCompiler
@_spi(LoomTools) import LoomUI
import LoomCore

public final class LoomDirectoryHost: LoomReadingDirectoryHost, LoomAgentHost {
    public let renderDirectory: URL
    public var onDemo: ((String, String, String?) -> Void)?
    public var drafts: (read: (String) -> String?, write: (String, String) -> Bool)?
    private let makeThemes: () -> [(name: String, theme: LoomTheme)]

    public init(bundled: @escaping () -> [String: URL], overrides: URL, renderDirectory: URL, prelude: String?, vocabulary: LoomDocs.HostVocabulary = LoomDocs.HostVocabulary(), context: @escaping () -> LoomUIContext, themes: @escaping () -> [(name: String, theme: LoomTheme)] = { [] }, strings: @escaping () -> [String: String] = { [:] }, signer: LoomOverrideSigner? = nil, requireSignatures: Bool = false, grantsAppAccess: Bool = false, userPrelude: LoomUserPrelude? = nil) {
        self.renderDirectory = renderDirectory
        self.makeThemes = themes
        var resolver = LoomScreenResolver(directory: overrides, prelude: prelude, signer: signer, requireSignatures: requireSignatures)
        resolver.grantsAppAccess = grantsAppAccess
        resolver.userPrelude = userPrelude
        super.init(resolver: resolver, bundled: bundled, overrides: overrides, vocabulary: vocabulary, context: context, strings: strings)
    }

    public override func draft(of id: String) -> String? {
        drafts?.read(id)
    }

    public func writeDraft(id: String, source: String) -> Bool {
        drafts?.write(id, source) ?? false
    }

    public var themes: [(name: String, theme: LoomTheme)] { makeThemes() }

    public static func repositoryScreens(root: URL) -> [String: URL] {
        LoomPortableCheck.repositoryScreens(root: root)
    }

    override func bundledOrigin(_ id: String) -> String {
        switch resolver.userPrelude?.status(id: id) ?? .inactive {
        case .inactive: return "bundled"
        case .applied: return "bundled, with the user's components"
        case let .waiting(reason): return "bundled, the user's components are not applied yet: \(reason)"
        case let .fallback(reason): return "bundled, the user's components can't apply: \(reason)"
        }
    }

    func screenURL(_ id: String) -> URL? { bundled()[id] }

    public lazy var reconciler = LoomOverrideReconciler(resolver: resolver, baseSource: { [weak self] in self?.bundledSource(of: $0) },
                                                        bundledDocument: { [weak self] in self?.bundledDocument(of: $0) })

    public func versionReport() -> [String: Any]? {
        guard resolver.tracksVersions, let versioning = LoomScreenResolver.versioning else { return nil }
        let changes = reconciler.overrideIDs().map { id -> [String: Any] in
            var entry = resolver.record(id: id)?.report ?? ["id": id, "state": LoomOverrideRecord.State.pending.rawValue, "base": "unknown", "reason": "made before versions were recorded"]
            entry["baseNow"] = resolver.currentBase(id: id)?.json
            entry["shown"] = resolver.activeOverrideSource(id: id) != nil
            return entry
        }
        return ["flavour": versioning.flavour, "build": versioning.build, "loomRevision": NSNumber(value: versioning.revision()), "abi": versioning.abi, "changes": changes]
    }

    public func pendingChanges() -> [[String: Any]] {
        reconciler.records().filter { !$0.state.isActive }.map { record in
            var entry = record.report
            entry["baseNow"] = resolver.currentBase(id: record.id)?.json
            if !record.diff.isEmpty {
                entry["diff"] = String(record.diff.prefix(LoomDirectoryHost.maxReportedText))
            } else if let previous = reconciler.previousSource(id: record.id) {
                entry["previousSource"] = String(previous.prefix(LoomDirectoryHost.maxReportedText))
            }
            return entry
        }
    }

    static let maxReportedText = 64 * 1024

    public func markChangeFailed(id: String, reason: String) throws {
        do { try reconciler.markFailed(id: id, reason: reason) } catch let e as LoomOverrideError { throw LoomToolError(e.description) }
    }

    public func retryChange(id: String) throws {
        do { try reconciler.retry(id: id) } catch let e as LoomOverrideError { throw LoomToolError(e.description) }
    }

    public func writeScreen(id: String, source: String) throws {
        try writeScreen(id: id, source: source, request: "")
    }

    public func writeScreen(id: String, source: String, request: String) throws {
        guard LoomAgentTools.isValidScreenId(id) else { throw LoomToolError("bad screen id") }
        let change = historyChange(id: id)
        do {
            let base = bundledSource(of: id)
            if resolver.tracksVersions && base == nil { throw LoomToolError("no baseline source for \(id)") }
            try resolver.writeOverride(id: id, source: source, request: request, baseSource: base)
        } catch let e as LoomOverrideError {
            throw LoomToolError(e.description)
        }
        change(source, request)
    }

    public func revertScreen(id: String) throws {
        guard LoomAgentTools.isValidScreenId(id) else { throw LoomToolError("bad screen id") }
        if (try? moveHistory(id: id, .goto(0))) != nil { return }
        try resolver.removeOverride(id: id)
    }

    public func writeComponents(_ source: String) throws {
        do { try resolver.writeComponents(source) } catch let e as LoomOverrideError { throw LoomToolError(e.description) }
    }

    public func revertComponents() throws {
        if (try? moveHistory(id: LoomOverrideHistory.componentsID, .goto(0))) != nil { return }
        do { try resolver.removeComponents() } catch let e as LoomOverrideError { throw LoomToolError(e.description) }
    }

    public func writeComponents(_ source: String, request: String) throws {
        let change = historyChange(id: LoomOverrideHistory.componentsID)
        try writeComponents(source)
        change(source, request)
    }

    public func demo(source: String, title: String, id: String?) {
        if let onDemo = onDemo { return onDemo(source, title, id) }
        let completion = LoomCompletionData(prelude: prelude, colorTokens: vocabulary.colors, fontStyles: vocabulary.fonts, images: vocabulary.images, localizationKeys: Array(table().keys))
        if let id = id, let url = bundled()[id], var config = LoomEditorConfiguration.bundledScreen(id: id, bundledURL: url, resolver: resolver, context: context, completion: completion, themes: themes) {
            config.source = source
            config.title = title
            LoomEditorWindow.present(config)
            return
        }
        LoomEditorWindow.present(LoomEditorConfiguration(title: title, source: source, context: context, prelude: [prelude, components()].compactMap { $0 }.joined(separator: "\n"), completion: completion, themes: themes))
    }

    public static func loadStrings(_ url: URL) -> [String: String] {
        (NSDictionary(contentsOf: url) as? [String: String]) ?? [:]
    }

    public static func loadCheckoutStrings(_ url: URL) throws -> [String: String] {
        let operation = LoomAssetServiceInterface.Operation.localization
        let bytes = try LoomPortableJSON.readBytes(url, limit: operation.maxInputBytes)
        let result = try LoomAssetClient.shared.value(bytes, operation: operation)
        return try LoomAssetMetadataDecoder.decode([String: String].self, from: result)
    }
}

extension LoomDirectoryHost {
    public var historyStore: LoomOverrideHistoryStore { LoomOverrideHistoryStore(resolver: resolver) }

    func shownSource(of id: String) -> String {
        id == LoomOverrideHistory.componentsID ? components() : source(of: id) ?? ""
    }

    func historyChange(id: String) -> (String, String) -> Void {
        let store = historyStore
        let prior = store.prepare(id: id)
        let previous = shownSource(of: id)
        let base = id == LoomOverrideHistory.componentsID ? nil : bundledSource(of: id)
        return { source, request in
            _ = try? store.installed(prior, source: source, request: request, summary: LoomOverrideHistory.summary(from: previous, to: source), baseSource: base)
        }
    }

    public func history(id: String) throws -> LoomOverrideHistory {
        guard LoomOverrideHistory.isValidID(id) else { throw LoomToolError("bad screen id") }
        do { return try historyStore.history(id: id) } catch let e as LoomOverrideError { throw LoomToolError(e.description) }
    }

    public func moveHistory(id: String, _ move: LoomOverrideHistory.Move) throws -> (history: LoomOverrideHistory, diff: String) {
        guard LoomOverrideHistory.isValidID(id) else { throw LoomToolError("bad screen id") }
        let isComponents = id == LoomOverrideHistory.componentsID
        if !isComponents, let problem = changeRefusal(id: id) { throw LoomToolError(problem) }
        let store = historyStore
        let before = shownSource(of: id)
        do {
            let current: LoomOverrideHistory
            do {
                current = try store.history(id: id)
            } catch let e as LoomOverrideError {
                guard move == .goto(0) else { throw e }
                try store.removeShown(id: id)
                let fresh = LoomOverrideHistory(id: id, created: store.now())
                try store.save(fresh)
                return (fresh, LoomAgentTools.shortDiff(from: before, to: shownSource(of: id), name: id))
            }
            let target = try current.target(move)
            let bundled = isComponents ? nil : bundledDocument(of: id)
            let module = !isComponents && resolver.isModule(id)
            let moved = try store.restore(id: id, to: target, baseSource: isComponents ? nil : bundledSource(of: id)) { candidate in
                if isComponents { return LoomAgentTools.componentsProblem(candidate, host: self) }
                if module { return self.resolver.validateModule(id: id, source: candidate) }
                return bundled.flatMap { self.resolver.validate(id: id, source: candidate, bundled: $0) }
            }
            return (moved, LoomAgentTools.shortDiff(from: before, to: shownSource(of: id), name: id))
        } catch let e as LoomOverrideError {
            throw LoomToolError(e.description)
        }
    }
}

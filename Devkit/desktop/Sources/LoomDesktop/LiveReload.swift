#if os(Linux) || os(Windows)
import CLoomHost
import Foundation
import LoomCore
@_spi(LoomDesktop) import LoomUI

struct FileWatch {
    private struct Stamp: Equatable {
        let size, file: UInt64?
        let modified: Date?

        init(_ path: String) {
            let found = try? FileManager.default.attributesOfItem(atPath: path)
            size = (found?[.size] as? NSNumber)?.uint64Value
            file = (found?[.systemFileNumber] as? NSNumber)?.uint64Value
            modified = found?[.modificationDate] as? Date
        }
    }

    private var stamps: [String: Stamp] = [:]
    private var changed: Set<String> = []

    mutating func follow(_ files: Set<String>) {
        stamps = stamps.filter { files.contains($0.key) }
        changed.formIntersection(files)
        for file in files where stamps[file] == nil {
            stamps[file] = Stamp(file)
            changed.insert(file)
        }
    }

    mutating func settledChanges() -> Set<String> {
        let moved = stamps.keys.filter { stamps[$0] != Stamp($0) }
        for file in moved { stamps[file] = Stamp(file) }
        changed.formUnion(moved)
        guard moved.isEmpty else { return [] }
        defer { changed = [] }
        return changed
    }
}

final class LiveReload {
    typealias Work = () -> Void

    private struct Draft {
        weak var document: Screen?
        let options: Options
        let cache: Screen.Cache
        let path: String

        init?(_ document: Screen, changed: Set<String>) {
            guard let options = document.options, let path = options.screen?.path, !document.inputs.isDisjoint(with: changed) else { return nil }
            (self.document, self.options, self.path, cache) = (document, options, path, Screen.Cache(document.cache))
        }
    }

    private let compile: (@escaping Work) -> Void
    private let deliver: (@escaping Work) -> Void
    private let queue = DispatchQueue(label: "loom.watch", qos: .utility)
    private let lock = NSLock()
    private var files = FileWatch()
    private var timer: DispatchSourceTimer?
    private var drafts: [Draft] = []
    private var waiting: Set<String> = []
    private var problems: [String: String] = [:]

    init(compile: @escaping (@escaping Work) -> Void = LiveReload.onCompileThread, deliver: @escaping (@escaping Work) -> Void = LiveReload.onMain) {
        (self.compile, self.deliver) = (compile, deliver)
        follow()
        Desktop.layersChanged = { [weak self] in self?.follow() }
    }

    deinit { timer?.cancel() }

    private static func onCompileThread(_ work: @escaping Work) {
        let thread = Thread(block: work)
        thread.name = "loom.watch.compile"
        thread.stackSize = 16 << 20
        thread.start()
    }

    private static func onMain(_ work: @escaping Work) {
        DispatchQueue.main.async(execute: work)
        loom_host_signal()
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let interval = LoomOverrideFileRules.defaultCoalescing
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(20))
        timer.setEventHandler { [weak self] in self?.look() }
        timer.resume()
        self.timer = timer
    }

    func look() {
        let changed = lock.withLock { files.settledChanges() }
        if !changed.isEmpty { deliver { [weak self] in self?.reload(changed) } }
    }

    private func follow() {
        let wanted = Desktop.documents.reduce(into: Set<String>()) { $0.formUnion($1.inputs) }
        lock.withLock { files.follow(wanted) }
    }

    private func reload(_ changed: Set<String>) {
        waiting.formUnion(changed)
        guard drafts.isEmpty else { return }
        drafts = Desktop.documents.compactMap { Draft($0, changed: waiting) }
        waiting = []
        guard !drafts.isEmpty else { return }
        let sources = drafts.map { (options: $0.options, cache: $0.cache) }
        compile { [weak self, deliver] in
            let results = sources.map { source in
                Result { try Screen.load(source.options, prelude: .cached(source.options.prelude, refresh: true), cache: source.cache) }
            }
            deliver { self?.show(results) }
        }
    }

    private func show(_ results: [Result<Document, Error>]) {
        let compiled = zip(drafts, results)
        drafts = []
        for (draft, result) in compiled {
            guard let document = draft.document, Desktop.documents.contains(where: { $0 === document }) else { continue }
            document.cache?.files = draft.cache.files
            do {
                _ = try result.get()
                try Desktop.window(of: document).perform { try Desktop.replace(document, with: Screen(draft.options, cache: draft.cache)) }
                problems[draft.path] = nil
            } catch {
                let problem = "\(error)"
                if !problems.values.contains(problem) { Log.warn(problem) }
                problems[draft.path] = problem
            }
        }
        follow()
        if !waiting.isEmpty { reload([]) }
    }
}

extension Desktop {
    static var live: LiveReload?

    fileprivate static var documents: [Screen] {
        windows.values.sorted { $0.id < $1.id }.flatMap { $0.layers.isEmpty ? [$0.screen].compactMap { $0 } : $0.layers.map(\.document) }
    }

    static func follow(_ screen: Screen) {
        self.screen = screen
        live = LiveReload()
        live?.start()
    }
}

extension Screen {
    struct Carried {
        let view: LoomReloadState
        let field: (id: String, selection: Range<Int>)?
        var slots: [String: Value] { view.slots }

        init(_ screen: Screen) {
            view = LoomReloadState(screen.runtime)
            field = screen.painter.field.flatMap { field in
                field.element.flatMap(LoomFocusTraversal.fieldId).map { ($0, field.edit.selection) }
            }
        }
    }

    fileprivate var inputs: Set<String> {
        Set((options?.files.map(\.path) ?? []) + (cache?.files ?? [])).reduce(into: []) { $0.formUnion(Self.links(from: $1)) }
    }

    private static func links(from path: String) -> Set<String> {
        var file = path, seen: Set<String> = []
        while seen.insert(file).inserted, let next = try? FileManager.default.destinationOfSymbolicLink(atPath: file) {
            file = URL(fileURLWithPath: next, relativeTo: URL(fileURLWithPath: file).deletingLastPathComponent()).standardizedFileURL.path
        }
        return seen.union([URL(fileURLWithPath: path).resolvingSymlinksInPath().path])
    }

    func restore(_ carried: Carried) {
        for _ in 0..<4 {
            guard let row = carried.view.rowOffset(in: runtime) else { break }
            place(row.scroll, at: CGPoint(x: row.scroll.scrollOffset.x, y: row.offset))
            relayout()
        }
        carried.view.restoreScrolls(in: runtime, place)
        relayout()
        guard let field = carried.field else { return }
        wantFocus(field.id, selectAll: false)
        if let edited = painter.field, edited.element.flatMap(LoomFocusTraversal.fieldId) == field.id, field.selection.upperBound <= edited.edit.length {
            edited.edit.select(field.selection)
        }
    }

    private func place(_ scroll: Element, at offset: CGPoint) {
        scroll.scrollOffset = CGPoint(x: min(max(0, offset.x), max(0, scroll.contentSize.width - scroll.frame.width)), y: min(max(0, offset.y), scroll.maxScrollOffset))
        scroll.sticksToBottom = scroll.scrollOffset.y >= scroll.maxScrollOffset - 0.5
    }
}
#endif

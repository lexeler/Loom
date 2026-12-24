import Foundation
import LoomCompiler
@_spi(LoomTools) import LoomUI
import LoomCore

public protocol LoomAgentHost: LoomReadingHost {
    var themes: [(name: String, theme: LoomTheme)] { get }
    var renderDirectory: URL { get }
    func bundledSource(of id: String) -> String?
    func writeScreen(id: String, source: String) throws
    func writeScreen(id: String, source: String, request: String) throws
    func revertScreen(id: String) throws
    func versionReport() -> [String: Any]?
    func pendingChanges() -> [[String: Any]]
    func markChangeFailed(id: String, reason: String) throws
    func retryChange(id: String) throws
    func writeComponents(_ source: String) throws
    func revertComponents() throws
    func demo(source: String, title: String, id: String?)
    func writeDraft(id: String, source: String) -> Bool
    func writeComponents(_ source: String, request: String) throws
    func history(id: String) throws -> LoomOverrideHistory
    func moveHistory(id: String, _ move: LoomOverrideHistory.Move) throws -> (history: LoomOverrideHistory, diff: String)
}

extension LoomAgentHost {
    public func bundledSource(of id: String) -> String? { nil }
    public func writeDraft(id: String, source: String) -> Bool { false }
    public func writeScreen(id: String, source: String, request: String) throws { try writeScreen(id: id, source: source) }
    public func versionReport() -> [String: Any]? { nil }
    public func pendingChanges() -> [[String: Any]] { [] }
    public func markChangeFailed(id: String, reason: String) throws { throw LoomToolError("this host does not keep change records") }
    public func retryChange(id: String) throws { throw LoomToolError("this host does not keep change records") }
    public func revertComponents() throws { throw LoomToolError("this host has no user component library to remove") }
    public func writeComponents(_ source: String, request: String) throws { try writeComponents(source) }
    public func history(id: String) throws -> LoomOverrideHistory { throw LoomToolError("this host keeps no change history") }
    public func moveHistory(id: String, _ move: LoomOverrideHistory.Move) throws -> (history: LoomOverrideHistory, diff: String) { throw LoomToolError("this host keeps no change history") }
}

public final class LoomAgentTools: LoomReadingTools {
    public let host: LoomAgentHost

    public var previewSkins: (() -> [String: () throws -> LoomPreviewSkin])?
    public var previewContracts = LoomHostProfile.current.previewContracts
    public var recordingView: ((String) throws -> LoomView?)?
    var recordings: [String: LoomRecording] = [:]

    public init(host: LoomAgentHost, contracts: Set<String> = LoomHostProfile.current.contractNames) {
        self.host = host
        super.init(reading: host, contracts: contracts)
    }

    public override class var specs: [LoomToolSpec] { screenSpecs + [
        LoomToolSpec(name: "loom_diff", description: "Compare screen history versions.", parameters: [("id", "string", "screen id"), ("version", "number", "baseline"), ("to", "number", "target"), ("points", "number", "geometry tolerance"), ("color", "number", "channel tolerance")], required: ["id", "version"]),
        LoomToolSpec(name: "loom_record_start", description: "Start a bounded, local recording.", parameters: [("screen", "string", "screen id"), ("seconds", "number", "1 through 60")], required: ["screen"]),
        LoomToolSpec(name: "loom_record_stop", description: "Stop local capture.", parameters: [("screen", "string", "screen id")], required: ["screen"]),
        LoomToolSpec(name: "loom_replay", description: "Rebuild a recorded frame in the VM.", parameters: [("screen", "string", "screen id"), ("step", "number", "frame index")], required: ["screen"]),
        LoomToolSpec(name: "loom_step", description: "Step forward or back.", parameters: [("screen", "string", "screen id"), ("direction", "string", "forward or back")], required: ["screen"]),
        LoomToolSpec(name: "loom_task", description: "Fix measured layout findings with bounded AST edits.", parameters: [("goal", "string", "layout rule"), ("screen", "string", "screen id"), ("budget", "number", "max attempts"), ("tokens", "number", "max estimated tokens"), ("variants", "array", "candidate edits")], required: ["goal", "screen", "budget"]),
        LoomToolSpec(name: "loom_ast", description: "Apply compiler edits after preview checks.", parameters: [("id", "string", "screen id"), ("edits", "array", "structural operations")], required: ["id", "edits"]),
        LoomToolSpec(name: "loom_contract_test", description: "Render a contract sample and inspect its invariants.", parameters: [("component", "string", "contract name"), ("skin", "string", "skin id")], required: ["component"]),
        LoomToolSpec(name: "loom_previews", description: "Compare screen or component variants in a labeled sheet.", parameters: [("screen", "string", "screen id"), ("component", "string", "contract name"), ("variants", "array", "sizes, skins, themes and edits")], required: ["variants"]),
    ] + LoomReadingTools.graphSpecs + [
        LoomToolSpec(name: "loom_budget", description: "Measure mock interactions against the screen budget.", parameters: [("screen", "string", "screen id")], required: ["screen"]),
        LoomToolSpec(name: "loom_query", description: "Find matching elements in a screen.", parameters: [("screen", "string", "screen id"), ("selector", "string", "kind=text and truncated")], required: ["screen", "selector"]),
        LoomToolSpec(name: "loom_tree", description: "Inspect a screen subtree.", parameters: [("screen", "string", "screen id"), ("element", "string", "id or @ path"), ("tokens", "number", "reply budget")], required: ["screen"]),
        LoomToolSpec(name: "loom_why", description: "Explain position, truncation or color.", parameters: [("screen", "string", "screen id"), ("element", "string", "id or @ path"), ("question", "string", "why")], required: ["screen", "element", "question"]),
        LoomToolSpec(name: "loom_render", description: "Renders Loom source or a screen to a PNG and returns its path, the element tree, emitted events and timings. With id and edits, renders the screen with the edits applied. Actions run in order: {\"tap\": \"text or id\"}, {\"set\": {\"slot\": value}}, {\"scroll\": dy}. App actions are recorded in skippedActions, not run.", parameters: [("source", "string", "Loom source"), ("id", "string", "screen id (instead of source)"), ("edits", "array", editsDescription), ("state", "object", "initial state slot values"), ("width", "number", "default 400"), ("height", "number", "default 700"), ("theme", "string", "theme name, e.g. Day or Night"), ("actions", "array", "interactions to run before capturing")], required: []),
        LoomToolSpec(name: "loom_write_screen", description: "Checks and installs a screen override; the running screen updates live. Ask the user first. Pass request, the user's wish in their words, so the change can be redone when the bundled screen changes. For a small change, loom_edit_screen sends only the edits.", parameters: [("id", "string", "screen id"), ("source", "string", "Loom source"), ("request", "string", "what the user asked for, kept with the change"), ("apply", "boolean", "while the screen is open in an editor that keeps drafts, true installs the change; without it the change becomes the editor's unapplied draft")], required: ["id", "source"]),
        LoomToolSpec(name: "loom_edit_screen", description: "Changes a screen by exact text replacements on its current source (the user's change if there is one, else the original), checks the result like loom_write_screen and installs it. Every old text must occur exactly once; the edits apply in order, all or none. Returns a short diff, or compile errors with line numbers and the line's text. dry_run checks without installing. Read the screen with loom_read_screen first and copy old text from it exactly.", parameters: [("id", "string", "screen id"), ("edits", "array", editsDescription), ("request", "string", "what the user asked for, kept with the change"), ("dry_run", "boolean", "check and return the diff without installing"), ("apply", "boolean", "while the screen is open in an editor that keeps drafts, true installs the change; without it the change becomes the editor's unapplied draft")], required: ["id", "edits"]),
        LoomToolSpec(name: "loom_revert_screen", description: "Goes back to the original screen (version 0, the same as loom_goto with version 0). The history is kept, so loom_redo brings the change back.", parameters: [("id", "string", "screen id")], required: ["id"]),
        LoomToolSpec(name: "loom_history", description: "Lists the versions of a screen (or of components) with the user's request, date and a short summary; version 0 is the original. Returns {current, versions}.", parameters: [("id", "string", "screen id, or components for the user component library")], required: ["id"]),
        LoomToolSpec(name: "loom_undo", description: "Steps a screen back to its previous version and installs it live. Returns {diff, version, versions, canUndo, canRedo}.", parameters: [("id", "string", "screen id, or components"), ("steps", "integer", "how many versions back, default 1")], required: ["id"]),
        LoomToolSpec(name: "loom_redo", description: "Steps a screen forward to the version an undo left and installs it live. A new change after an undo drops the versions ahead of it. Returns {diff, version, versions, canUndo, canRedo}.", parameters: [("id", "string", "screen id, or components"), ("steps", "integer", "how many versions forward, default 1")], required: ["id"]),
        LoomToolSpec(name: "loom_goto", description: "Installs one version from loom_history live; version 0 is the original screen. Returns {diff, version, versions, canUndo, canRedo}.", parameters: [("id", "string", "screen id, or components"), ("version", "integer", "a version number from loom_history")], required: ["id", "version"]),
        LoomToolSpec(name: "loom_version", description: "Reports the host's flavour, build, Loom revision and ABI, and every screen change with the base it was made against and its state: current, reapplied (merged onto a newer screen), pending (waiting to be redone) or failed.", parameters: [], required: []),
        LoomToolSpec(name: "loom_pending_changes", description: "Lists changes that could not follow a newer bundled screen, with the user's request, the old diff and the reason. Redo one with loom_read_screen (now the new screen) and loom_write_screen; mark it failed if it can't be redone, or retry a failed one.", parameters: [("failed", "string", "screen id whose redo failed"), ("reason", "string", "why it failed"), ("retry", "string", "screen id of a failed change to queue again")], required: []),
        LoomToolSpec(name: "loom_read_components", description: "Returns the user component library (components.loom) and the host prelude's shared constants with their values. The library follows the prelude in every override and, where the host recompiles its screens with it, in every screen that is not locked or sensitive.", parameters: [], required: []),
        LoomToolSpec(name: "loom_write_components", description: "Checks and replaces the user component library. It may redefine a prelude constant (let pageInset = 24) or a prelude component; the later definition wins. Changing a shared constant is the preferred way to change spacing everywhere. Every installed library is a version that loom_undo, loom_redo and loom_goto reach with the id components. dry_run returns the diff without writing.", parameters: [("source", "string", "Loom source with constant and component declarations only"), ("request", "string", "what the user asked for, kept with the version"), ("dry_run", "boolean", "check and return the diff without writing")], required: ["source"]),
        LoomToolSpec(name: "loom_revert_components", description: "Goes back to no user component library (version 0 of components, the same as loom_goto with version 0), so every screen uses the host prelude again. The history is kept, so loom_redo brings the library back.", parameters: [], required: []),
        LoomToolSpec(name: "loom_demo", description: "Opens the Loom editor with a live preview so the user can see and try the source.", parameters: [("source", "string", "Loom source"), ("id", "string", "screen id (instead of source, or to save into)"), ("title", "string", "window title")], required: []),
    ] }

    override func dispatch(_ name: String, _ args: [String: Any]) throws -> [String: Any] {
        switch name {
        case "loom_contract_test": return try contractTest(args)
        case "loom_previews": return try previews(args)
        case "loom_record_start", "loom_record_stop", "loom_replay", "loom_step":
            return try trace(name, id: screenId(["id": string(args, "screen")]), args: args)
        case "loom_budget":
            let id = try screenId(["id": string(args, "screen")])
            guard let source = host.source(of: id) else { throw LoomToolError("Screen unavailable") }
            let file = (host as? LoomDirectoryHost)?.screenURL(id)
            let scenario = try file.map { try LoomScenarioFile.load(beside: $0).resolve(nil) } ?? LoomScenario()
            let document = try compile(source, id: id, useCurrentSource: true)
            return try LoomDeveloperTools(trust: host.overrideTrust).measureBudget(document, file: file, scenario: scenario, registry: host.overrideLibraries, trust: host.overrideTrust)
        case "loom_diff":
            let id = try screenId(args)
            let before = try historical(id, args, "version")
            let after = try args["to"] == nil ? host.source(of: id) : historical(id, args, "to")
            guard let after else { throw LoomToolError("No current source") }
            return ["changes": try visualDiff(id, before, after, args)]
        case "loom_tree", "loom_why", "loom_query":
            var preview = args
            preview["id"] = try string(args, "screen")
            if name == "loom_query" { _ = try string(args, "selector") }
            if name == "loom_why" {
                _ = try string(args, "element")
                _ = try string(args, "question")
            }
            return try render(preview, inspect: true)
        case "loom_render":
            return try render(args)
        case "loom_task":
            let id = try screenId(["id": string(args, "screen")])
            return try task(id, goal: string(args, "goal"), attempts: count(args, "budget") ?? 0, tokens: count(args, "tokens") ?? 4000, args: args)
        case "loom_ast":
            guard let edits = args["edits"] as? [[String: String]], edits.allSatisfy({ $0["op"] != nil }) else { throw LoomToolError("Expected structural operations") }
            return try dispatch("loom_edit_screen", args)
        case "loom_write_screen", "loom_edit_screen":
            let id = try screenId(args)
            let source = try name == "loom_write_screen" ? string(args, "source") : patched(id: id, args["edits"])
            var report = try check(source, id: id)
            report["installed"] = false
            guard report["errors"] == nil, report["contract"] == nil else { return report }
            let original = host.draft(of: id) ?? host.source(of: id)
            if host.moduleImporters(of: id) == nil, let original {
                do {
                    var review = try transaction(id, original, source)
                    if var previews = review["previews"] as? [[String: Any]], !previews.isEmpty {
                        report["changes"] = previews[0].removeValue(forKey: "changes")
                        review["previews"] = previews
                    }
                    report["transaction"] = review
                    guard review["passed"] as? Bool == true else { return report }
                } catch {
                    report["transaction"] = ["passed": false, "failures": [String(describing: error)]] as [String: Any]
                    return report
                }
            }
            guard args["dry_run"] as? Bool != true else { return report }
            guard original == (host.draft(of: id) ?? host.source(of: id)) else { throw LoomToolError("Screen changed during validation") }
            if args["apply"] as? Bool != true, host.writeDraft(id: id, source: source) {
                return LoomAgentTools.drafted(id, report: report)
            }
            try host.writeScreen(id: id, source: source, request: (args["request"] as? String) ?? "")
            var installed = applied(id, diff: report["diff"])
            installed["changes"] = report["changes"]
            installed["transaction"] = report["transaction"]
            return installed
        case "loom_revert_screen":
            let id = try screenId(args)
            let before = host.source(of: id) ?? ""
            try host.revertScreen(id: id)
            return applied(id, diff: LoomAgentTools.shortDiff(from: before, to: host.source(of: id) ?? "", name: id))
        case "loom_history":
            return try host.history(id: try historyId(args)).report
        case "loom_undo", "loom_redo", "loom_goto":
            let id = try historyId(args)
            if name == "loom_goto", let element = args["element"] as? String {
                guard let current = host.source(of: id), host.draft(of: id) == nil else { throw LoomToolError("Save the screen first") }
                var edit = ["op": "restore", "element": element, "prior": try historical(id, args, "version")]
                edit["property"] = args["property"] as? String
                let source = try (LoomCompilation.editSource ?? LoomElementSource.edit)(current, edit)
                return try dispatch("loom_edit_screen", ["id": id, "edits": [["old": current, "new": source]], "request": "Restore " + element, "apply": true])
            }
            if args["property"] != nil { throw LoomToolError("Specify an element to restore") }
            let move: LoomOverrideHistory.Move
            switch name {
            case "loom_undo": move = .undo(try count(args, "steps") ?? 1)
            case "loom_redo": move = .redo(try count(args, "steps") ?? 1)
            default:
                guard let version = try count(args, "version") else { throw LoomToolError("missing version; see loom_history") }
                move = .goto(version)
            }
            let moved = try host.moveHistory(id: id, move)
            var out = moved.history.cursor
            out["diff"] = moved.diff
            return out
        case "loom_version":
            return host.versionReport() ?? ["tracked": false]
        case "loom_pending_changes":
            if let id = args["failed"] as? String, !id.isEmpty {
                try host.markChangeFailed(id: id, reason: (args["reason"] as? String) ?? "")
            }
            if let id = args["retry"] as? String, !id.isEmpty {
                try host.retryChange(id: id)
            }
            return ["changes": host.pendingChanges()]
        case "loom_read_components":
            let source = host.components()
            return ["source": source, "constants": LoomAgentTools.constantsReport(prelude: host.prelude, components: source)]
        case "loom_write_components":
            let source = try string(args, "source")
            do {
                let libraries = host.overrideLibraries
                let document = try LoomCompilation.document(source + "\nText(\"\")", prelude: host.prelude, libraries: libraries, trust: host.overrideTrust)
                if let problem = libraries.violation(document, trust: host.overrideTrust) { throw LoomToolError(problem) }
                let asPrelude = try LoomCompilation.document("Text(\"\")", prelude: [host.prelude, source].compactMap { $0 }.joined(separator: "\n"), libraries: libraries, trust: host.overrideTrust)
                if let problem = libraries.violation(asPrelude, trust: host.overrideTrust) { throw LoomToolError(problem) }
            } catch { throw LoomToolError("components do not compile: \(error)") }
            if args["dry_run"] as? Bool == true {
                let diff = LoomTextMerge.unifiedDiff(from: host.components(), to: source, name: "components.loom") ?? ""
                return ["written": false, "components": LoomSyntax.components(source).map { $0.name }, "constants": LoomAgentTools.constants(in: source).map { $0.name }, "diff": diff]
            }
            let before = host.components()
            try host.writeComponents(source, request: (args["request"] as? String) ?? "")
            return applied(LoomOverrideHistory.componentsID, diff: LoomAgentTools.shortDiff(from: before, to: host.components(), name: LoomOverrideHistory.componentsID))
        case "loom_revert_components":
            let before = host.components()
            try host.revertComponents()
            return applied(LoomOverrideHistory.componentsID, diff: LoomAgentTools.shortDiff(from: before, to: host.components(), name: LoomOverrideHistory.componentsID))
        case "loom_demo":
            let id = try args["id"] == nil ? nil : screenId(args)
            guard let source = (args["source"] as? String) ?? id.flatMap({ host.source(of: $0) }) else { throw LoomToolError("pass source or id") }
            host.demo(source: source, title: (args["title"] as? String) ?? id ?? "Loom demo", id: id)
            return ["shown": true]
        default:
            return try super.dispatch(name, args)
        }
    }

    func applied(_ id: String, diff: Any?) -> [String: Any] {
        var out = (try? host.history(id: id))?.cursor ?? [:]
        out["diff"] = diff as? String ?? ""
        return out
    }

    private func historical(_ id: String, _ args: [String: Any], _ key: String) throws -> String {
        guard let number = try count(args, key) else { throw LoomToolError("Missing " + key) }
        if number == 0, let source = host.bundledSource(of: id) { return source }
        guard let version = try host.history(id: id).version(number) else { throw LoomToolError("No such version") }
        return version.source
    }

    private func visualDiff(_ id: String, _ before: String, _ after: String, _ args: [String: Any]) throws -> [[String: Any]] {
        func rows(_ source: String) throws -> [[String: Any]] {
            let preview = try render(["id": id, "source": source, "tokens": 64000, "width": args["width"] ?? 400], inspect: true)
            guard let rows = preview["elements"] as? [[String: Any]] else { throw LoomToolError("Cannot preview " + id) }
            return rows
        }
        return try LoomElementDiff.compare(rows(before), rows(after), points: tolerance(args, "points") ?? 0, color: count(args, "color") ?? 0)
    }

    private func historyId(_ args: [String: Any]) throws -> String {
        let id = try string(args, "id")
        guard id != LoomOverrideHistory.componentsID else { return id }
        let screen = try screenId(args)
        if let problem = host.changeRefusal(id: screen) { throw LoomToolError(problem) }
        return screen
    }

    private func tolerance(_ args: [String: Any], _ key: String) throws -> Double? {
        guard let value = args[key] else { return nil }
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue >= 0, number.doubleValue <= 1_000_000 else { throw LoomToolError("\(key) must be a non-negative number") }
        return number.doubleValue
    }

    public static func componentsProblem(_ source: String, host: LoomAgentHost) -> String? {
        do {
            let libraries = host.overrideLibraries
            let document = try LoomCompilation.document(source + "\nText(\"\")", prelude: host.prelude, libraries: libraries, trust: host.overrideTrust)
            if let problem = libraries.violation(document, trust: host.overrideTrust) { return problem }
            let asPrelude = try LoomCompilation.document("Text(\"\")", prelude: [host.prelude, source].compactMap { $0 }.joined(separator: "\n"), libraries: libraries, trust: host.overrideTrust)
            return libraries.violation(asPrelude, trust: host.overrideTrust)
        } catch {
            return "components do not compile: \(error)"
        }
    }

    public static func constants(in source: String?) -> [(name: String, value: String)] {
        var found: [(name: String, value: String)] = []
        for line in (source ?? "").split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) where line.hasPrefix("let ") {
            let declaration = line.dropFirst(4)
            guard let equals = declaration.firstIndex(of: "=") else { continue }
            let name = declaration[..<equals].trimmingCharacters(in: .whitespaces)
            let value = declaration[declaration.index(after: equals)...].trimmingCharacters(in: .whitespaces)
            guard let first = name.first, first.isLetter || first == "_", name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }), !value.isEmpty else { continue }
            found.append((name, value))
        }
        return found
    }

    static func constantsReport(prelude: String?, components: String) -> [[String: String]] {
        let overridden = Dictionary(constants(in: components).map { ($0.name, $0.value) }, uniquingKeysWith: { _, last in last })
        return constants(in: prelude).map { constant in
            var entry = ["name": constant.name, "value": constant.value]
            if let value = overridden[constant.name] { entry["user"] = value }
            return entry
        }
    }

    static let maxDiffLines = LoomPortableAST.maxDiffLines

    static func shortDiff(from old: String, to new: String, name: String) -> String {
        LoomPortableAST.shortDiff(from: old, to: new, name: name)
    }

    static let maxEdits = LoomPortableAST.maxEdits

    static func drafted(_ id: String, report: [String: Any]) -> [String: Any] {
        var out: [String: Any] = ["installed": false, "draft": true, "id": id,
                                  "note": "Saved as the unapplied change in the open editor. The user applies it with Run; to apply it yourself when asked, call again with apply true."]
        out["transaction"] = report["transaction"]
        out["changes"] = report["changes"]
        out["diff"] = report["diff"]
        return out
    }

    static func apply(_ edits: [[String: Any]], to base: String) throws -> String {
        try LoomPortableAST.apply(edits, to: base)
    }

    private func render(_ args: [String: Any], inspect: Bool = false) throws -> [String: Any] {
        let id = try args["id"] == nil ? nil : screenId(args)
        let supplied: String?
        if let id, args["edits"] != nil {
            supplied = try patched(id: id, args["edits"])
        } else {
            supplied = args["source"] as? String
        }
        guard let source = supplied ?? id.flatMap({ host.source(of: $0) }) else { throw LoomToolError("pass source or id") }
        let doc: Document
        do {
            doc = try compile(source, id: id, useCurrentSource: supplied == nil)
        } catch let e as LoomCompilation.Failure {
            return compileErrors(e)
        }
        if let id { doc.symbols?.assignRootFile(id + ".loom") }
        var context = host.context
        if let name = args["theme"] as? String {
            guard let theme = host.themes.first(where: { $0.name.lowercased() == name.lowercased() })?.theme else { throw LoomToolError("unknown theme \(name); themes: \(host.themes.map { $0.name }.joined(separator: ", "))") }
            context.theme = theme
        }
        context.nativeControls = []
        var skippedActions: [String] = []
        context.libraries = context.libraries.recordingActions(keeping: .standard) { name in
            if !skippedActions.contains(name) { skippedActions.append(name) }
        }
        func dimension(_ key: String, _ fallback: Double) -> CGFloat {
            let v = (args[key] as? NSNumber)?.doubleValue ?? fallback
            return CGFloat(v.isFinite ? max(1, min(4096, v.rounded())) : fallback)
        }
        let size = CGSize(width: dimension("width", 400), height: dimension("height", 700))
        let state = ((args["state"] as? [String: Any]) ?? [:]).mapValues { Value(json: $0) }
        let t0 = ProcessInfo.processInfo.systemUptime
        let view = LoomView(document: doc, context: context, initialState: state, frame: CGRect(origin: .zero, size: size), startsSources: false)
        view.trust = .user
        var events: [[String: Any]] = []
        view.onEmit = { [unowned view] name, values in
            let redactor = view.runtime.redactor()
            events.append(["event": name, "args": values.map { redactor.value($0).json }])
        }
        view.updateNow()
        let firstMs = (ProcessInfo.processInfo.systemUptime - t0) * 1000
        var notes: [String] = []
        for action in (args["actions"] as? [[String: Any]]) ?? [] {
            if let target = action["tap"] as? String {
                guard let e = view.findTappable(target) else {
                    notes.append("nothing tappable matches \"\(target)\"")
                    continue
                }
                view.tap(e)
            } else if let values = action["set"] as? [String: Any] {
                for (k, v) in values { view.runtime.set(k, Value(json: v)) }
            } else if let dy = (action["scroll"] as? NSNumber)?.doubleValue, let scroll = view.firstScroll() {
                view.scroll(scroll, by: CGFloat(dy))
            }
            view.updateNow()
        }
        if !skippedActions.isEmpty { notes.append("previews don't run app actions; skipped: \(skippedActions.joined(separator: ", "))") }
        if inspect {
            if let selector = args["selector"] as? String {
                return try LoomElementIndex(view.inspectionRows()).query(selector, tokens: args["tokens"] as? Int ?? 2000)
            }
            let element = args["element"] as? String
            let rows = view.agentTree(limit: 5000, details: true, element: element, question: args["question"] as? String, tokens: args["tokens"] as? Int ?? 8000)
            if let element, rows.isEmpty { throw LoomToolError("No element \(element) within the budget") }
            return ["elements": rows]
        }
        let url = host.renderDirectory.appendingPathComponent("loom-\(UUID().uuidString.prefix(8)).png")
        try? FileManager.default.createDirectory(at: host.renderDirectory, withIntermediateDirectories: true)
        guard let png = view.snapshotPNG(scale: 2) else { throw LoomToolError("render failed") }
        try png.write(to: url)
        let redactor = view.runtime.redactor()
        var finalState: [String: Any] = [:]
        for slot in doc.state { finalState[slot.name] = view.runtime.value(of: slot.name).map { redactor.slot(slot.name, $0).json } ?? NSNull() }
        var out: [String: Any] = ["png": url.path, "width": size.width, "height": size.height, "renderMs": round(firstMs * 10) / 10, "layers": view.metrics.liveLayers, "events": events, "state": finalState, "tree": view.agentTree(limit: 400)]
        if !notes.isEmpty { out["notes"] = notes }
        if !skippedActions.isEmpty { out["skippedActions"] = skippedActions }
        return out
    }
}

extension Value {
    public init(json: Any) {
        switch json {
        case let n as NSNumber where CFGetTypeID(n) == CFBooleanGetTypeID(): self = .bool(n.boolValue)
        case let n as NSNumber: self = n.doubleValue == n.doubleValue.rounded() && abs(n.doubleValue) < 1e15 ? .int(n.intValue) : .double(n.doubleValue)
        case let s as String: self = .string(s)
        case let a as [Any]: self = .list(a.map { Value(json: $0) })
        case let d as [String: Any]: self = .record(d.mapValues { Value(json: $0) })
        default: self = .null
        }
    }
}

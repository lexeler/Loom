import Foundation
@_spi(LoomTools) import LoomCore
@_spi(LoomTools) import LoomUI

final class LoomRecording {
    private let trace: LoomRecordingTrace<LoomView.LoomScrollPosition>
    private let document: Document
    private let registry: LoomLibraries
    private let trust: LoomTrust
    private let context: LoomUIContext
    private let scenario: LoomScenario
    private weak var view: LoomView?
    private var rtl = false
    var allowed: ((LoomView) -> Bool)?

    init(document: Document, context: LoomUIContext, registry: LoomLibraries, trust: LoomTrust,
         scenario: LoomScenario, seconds: Int, live: Bool, clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) throws {
        self.trace = try LoomRecordingTrace(document: document, seconds: seconds, live: live, clock: clock)
        self.document = document
        self.registry = registry
        self.trust = trust
        self.context = context
        self.scenario = scenario
    }

    func attach(_ target: LoomView) throws {
        guard target.traceFrame == nil else {
            throw LoomToolError("Cannot record a secure or already recorded view")
        }
        try trace.attach(to: target.runtime)
        view = target
        rtl = target.userInterfaceLayoutDirection == .rightToLeft
        target.traceFrame = { [weak self] in self?.capture($0) }
        if trace.live { capture(target) }
    }

    private func capture(_ view: LoomView) {
        guard trace.isAttached(to: view.runtime), allowed?(view) != false, view.runtime.secretSlots.isEmpty else {
            view.traceFrame = nil
            self.view = nil
            trace.reset()
            return
        }
        let scroll = view.scrollPosition()
        trace.capture(size: view.bounds.size, slots: view.runtime.slots, scroll: scroll, scrollKey: scroll?.key, rows: view.agentTree(limit: 513))
    }

    func detach() {
        view?.traceFrame = nil
        view = nil
        trace.detach()
    }

    deinit { detach() }

    var summary: [String: Any] {
        trace.summary(recording: view != nil)
    }

    func export() throws -> String {
        try trace.export()
    }

    func replay(_ index: Int? = nil, direction: String? = nil, element: String? = nil, anonymize: Bool = false) throws -> [String: Any] {
        try trace.replay(index: index, direction: direction, element: element, anonymize: anonymize, recording: view != nil) { frame, state in
            let mocks = LoomMockSession(recordCalls: false)
            var sandbox = context
            let strings = scenario.strings
            let baseLocalize = context.localize
            sandbox.localize = { strings[$0]?.asString ?? baseLocalize($0) }
            sandbox.libraries = mocks.libraries(registry, document: document, responses: scenario.libraries)
            for name in document.functions where registry.functions(named: name).contains(where: { $0.kind == .action }) {
                sandbox.libraries.implementAction(name) { _, _ in }
            }
            let view = LoomView(document: document, context: sandbox, initialState: state, frame: CGRect(origin: .zero, size: frame.size),
                                trust: trust, startsSources: false, rendersInitially: false)
            view.runtime.developerTimerClock = { _, _, _ in nil }
            view.userInterfaceLayoutDirection = rtl ? .rightToLeft : .leftToRight
            view.shapesOffMain = false
            view.updateNow()
            if let scroll = frame.scroll { view.setScrollPosition(scroll) }
            return (view.agentTree(limit: 513), view.agentTree(limit: 80, details: true, element: element, tokens: 2400))
        }
    }
}

extension LoomDeveloperTools {
    func record(_ file: URL, scenario name: String?, width: Double?, step: Int, element: String?, anonymize: Bool) throws -> [String: Any] {
        let scenario = try LoomScenarioFile.load(beside: file).resolve(name)
        let document = try compile(file)
        let trace = try LoomRecording(document: document, context: context(for: scenario), registry: registry, trust: trust, scenario: scenario, seconds: 30, live: false)
        let session = try LoomDeveloperSession(document, context: context(for: scenario), registry: registry, scenario: scenario, diagnostics: nil, recordCalls: false, trust: trust, trace: trace)
        try session.playScenario()
        if let width {
            guard (1...4096).contains(width) else { throw LoomToolError("Invalid width") }
            session.view.setFrameSize(CGSize(width: width, height: session.view.bounds.height))
            session.view.updateNow()
        }
        trace.detach()
        return try trace.replay(step, element: element, anonymize: anonymize)
    }
}

extension LoomAgentTools {
    public func clearRecordings() {
        recordings.values.forEach { $0.detach() }
        recordings.removeAll()
    }

    func trace(_ command: String, id: String, args: [String: Any]) throws -> [String: Any] {
        guard Thread.isMainThread else { throw LoomToolError("Recording requires the main thread") }
        if command == "loom_record_start" {
            guard recordings[id] != nil || recordings.count < 4 else { throw LoomToolError("Discard an existing recording first") }
            let live = args["mode"] as? String == "live"
            let target = live ? try recordingView?(id) : nil
            if live && target == nil { throw LoomToolError("Live capture needs an unlocked, visible Debug screen and recording enabled") }
            guard let source = host.source(of: id) else { throw LoomToolError("Missing screen") }
            let document = try target?.runtime.document ?? compile(source, id: id, useCurrentSource: true)
            let file = (host as? LoomDirectoryHost)?.screenURL(id)
            let scenario = try live ? LoomScenario() : file.map { try LoomScenarioFile.load(beside: $0).resolve(args["scenario"] as? String) } ?? LoomScenario()
            let context = LoomUIContext(theme: target?.theme ?? host.context.theme, localize: host.context.localize)
            let trace = try LoomRecording(document: document, context: context, registry: host.overrideLibraries, trust: host.overrideTrust,
                                          scenario: scenario, seconds: args["seconds"] as? Int ?? 30, live: live)
            recordings[id]?.detach()
            if let target {
                trace.allowed = { [weak self] view in (try? self?.recordingView?(id)) === view }
                try trace.attach(target)
            } else {
                let session = try LoomDeveloperSession(document, context: context, registry: host.overrideLibraries, scenario: scenario,
                                                       diagnostics: nil, recordCalls: false, trust: host.overrideTrust, trace: trace)
                try session.playScenario()
                trace.detach()
            }
            recordings[id] = trace
            return trace.summary
        }
        guard let trace = recordings[id] else { throw LoomToolError("Start a recording first") }
        if command == "loom_record_stop" {
            trace.detach()
            var result = trace.summary
            if args["anonymize"] as? Bool == true { result["export"] = try trace.export() }
            if args["discard"] as? Bool == true { recordings.removeValue(forKey: id) }
            return result
        }
        return try trace.replay(args["step"] as? Int, direction: command == "loom_step" ? args["direction"] as? String ?? "forward" : nil,
                                element: args["element"] as? String, anonymize: args["anonymize"] as? Bool == true)
    }
}

import Foundation
import LoomCompiler
import LoomCore
import LoomUI

public final class LoomPreviewPane: LoomHostView, LoomConsentSubject {
    private struct Live {
        weak var pane: LoomPreviewPane?
    }

    private static var live: [Live] = []
    static var livePanes: [LoomPreviewPane] { live.compactMap(\.pane) }
    private static let compileQueue = DispatchQueue(label: "LoomPreviewPane.compile", qos: .userInitiated)
    private static let minimumSide: CGFloat = 120
    private static let gateDocument = Result { try LoomCompiler.compile(EditorChromeDocuments.consentGate, trust: .app) }

    public private(set) var configuration: LoomEditorConfiguration
    public private(set) var preview: LoomView?
    public var onChange: (() -> Void)?
    public var maxTreeRows = 400
    public var error: String? { session.error }
    public var blocked: (title: String, detail: String)? { session.blocked }
    public var events: [LoomPreviewEvent] { eventLog.events }
    public var maxEvents: Int {
        get { eventLog.maxEvents }
        set { eventLog.maxEvents = newValue }
    }
    public var source: String { session.source(fallback: configuration.source) }

    private let eventLog = LoomPreviewEventLog()
    private var session = LoomPreviewSessionState<EditorCompilation>(source: { $0.source })
    private(set) var consentGate: LoomView?
#if !LOOM_PORTABLE
    private let canvas = PreviewCanvas()
    private var gateHost: LoomChromeHostView?
#endif
    private var revision = 0
    private var pendingCompile: DispatchWorkItem?
    private var pendingNotify = false

    public init(configuration: LoomEditorConfiguration, frame: CGRect = CGRect(x: 0, y: 0, width: 480, height: 600)) {
        self.configuration = configuration
        super.init(frame: frame)
        prepareCanvas()
        Self.live.removeAll { $0.pane == nil }
        Self.live.append(Live(pane: self))
    }

    public required convenience init(frame: CGRect) {
        self.init(configuration: LoomEditorConfiguration(title: "", source: "", context: LoomUIContext(theme: .light, localize: { $0 })), frame: frame)
    }

    deinit { pendingCompile?.cancel() }

    private var isDark: Bool { configuration.context.theme.isDark }
    private var previewFrame: CGRect { CGRect(x: 0, y: 0, width: max(Self.minimumSide, bounds.width), height: max(Self.minimumSide, bounds.height)) }

#if LOOM_PORTABLE
    public override func frameSizeDidChange(from previous: CGSize) {
        super.frameSizeDidChange(from: previous)
        fillPane()
    }
#else
    required init?(coder: NSCoder) { nil }

    public override func setFrameSize(_ newSize: CGSize) {
        super.setFrameSize(newSize)
        fillPane()
    }
#endif

    private func fillPane() {
#if LOOM_PORTABLE
        preview?.frame = previewFrame
        consentGate?.frame = bounds
#else
        canvas.frame = bounds
        gateHost?.frame = bounds
#endif
    }

    public func configure(_ configuration: LoomEditorConfiguration) {
        release()
        self.configuration = configuration
        prepareCanvas()
        eventLog.clear()
        update(source: configuration.source, immediately: true)
    }

    public func update(source text: String, immediately: Bool = false) {
        pendingCompile?.cancel()
        revision += 1
        let ticket = revision, configuration = configuration
        let work = DispatchWorkItem { [weak self] in
            let done = DispatchSemaphore(value: 0)
            let thread = Thread {
                let result = autoreleasepool { Result { try EditorCompilation(text, configuration: configuration) } }
                DispatchQueue.main.async {
                    guard let self, self.revision == ticket else { return }
                    self.pendingCompile = nil
                    self.apply(result)
                }
                done.signal()
            }
            thread.stackSize = 64 * 1024 * 1024
            thread.qualityOfService = .userInitiated
            thread.start()
            done.wait()
        }
        pendingCompile = work
        Self.compileQueue.asyncAfter(deadline: .now() + (immediately ? 0 : 0.12), execute: work)
    }

    func apply(_ result: Result<EditorCompilation, Error>) {
        switch result {
        case let .failure(error): session.fail(error)
        case let .success(compiled):
            let problem = configuration.validatesBeforePreview ? configuration.validate?(compiled.document) : nil
            let consent = problem == nil ? LoomEditorConsent.installed?.check(self, compiled.document, compiled.source) ?? .allowed : .allowed
            switch session.evaluate(compiled, validatesBeforePreview: configuration.validatesBeforePreview, preValidationError: problem, consent: consent) {
            case .show:
                show(compiled.document)
                session.activate(compiled)
                if !configuration.validatesBeforePreview, let problem = configuration.validate?(compiled.document) {
                    session.fail(LoomCompilation.Failure(message: problem))
                }
            case let .blocked(title, detail): block(title: title, detail: detail)
            case .error, .recompile: break
            }
        }
        onChange?()
    }

    private func show(_ document: Document) {
        closeGate()
        if let preview {
            configuration.documentScope?.detach(preview.runtime)
            preview.update(context: configuration.context, document: document)
            _ = configuration.documentScope?.attach(preview.runtime)
            return
        }
        let view = LoomView(document: document, context: configuration.context, initialState: configuration.initialState, frame: stageFrame,
                            images: configuration.images, media: configuration.media, trust: configuration.trust, rendersInitially: false)
        view.routesKeys = true
        view.onEmit = { [weak self] name, arguments in self?.record(name, arguments) }
        view.onUpdate = { [weak self] _ in self?.notifySoon() }
        _ = configuration.documentScope?.attach(view.runtime)
        preview = view
        stage(view)
        view.updateNow()
    }

    private func block(title: String, detail: String) {
        stopPreview()
        if consentGate == nil { openGate() }
        consentGate?.runtime.set("title", .string(title))
        consentGate?.runtime.set("detail", .string(detail))
        consentGate?.updateNow()
    }

    private func openGate() {
        let review: (String, [Value]) -> Void = { [weak self] name, _ in
            if name == "review" { self?.reviewConsent() }
        }
#if LOOM_PORTABLE
        guard let document = try? Self.gateDocument.get() else { return }
        let context = LoomUIContext(theme: CodeEditorInk(isDark: isDark).theme(), localize: { $0 })
        let gate = LoomView(document: document, context: context, frame: bounds, trust: .app, rendersInitially: false)
        gate.onEmit = review
        addSubview(gate)
        consentGate = gate
#else
        let host = LoomChromeHostView(source: EditorChromeDocuments.consentGate, frame: bounds)
        host.onEmit = review
        addSubview(host)
        gateHost = host
        consentGate = host.loomView
#endif
    }

    private func closeGate() {
#if LOOM_PORTABLE
        consentGate?.removeFromSuperview()
#else
        gateHost?.removeFromSuperview()
        gateHost = nil
#endif
        consentGate = nil
    }

    private func prepareCanvas() {
#if LOOM_PORTABLE
        backgroundColor = CodeEditorInk.color(EditorDesignPalette.canvasBackground(dark: isDark))
#else
        canvas.deviceTitle = configuration.title
        canvas.frame = bounds
        if canvas.superview == nil { addSubview(canvas) }
#endif
    }

    private var stageFrame: CGRect {
#if LOOM_PORTABLE
        return previewFrame
#else
        return canvas.bounds
#endif
    }

    private func stage(_ view: LoomView?) {
#if LOOM_PORTABLE
        if let view { addSubview(view) } else { preview?.removeFromSuperview() }
#else
        canvas.preview = view
        if view != nil { canvas.layoutSubtreeIfNeeded() }
#endif
    }

    public func reviewConsent() {
        guard let pending = session.blockedCompilation, let consent = LoomEditorConsent.installed else { return }
        consent.review(self, pending.document, pending.source) { [weak self] in
            guard let self else { return }
            switch session.reviewConsent(pending) {
            case .show:
                show(pending.document)
                onChange?()
            case .recompile: update(source: source, immediately: true)
            case .blocked, .error: break
            }
        }
    }

    static func recheckConsent() {
        for pane in livePanes { pane.recheckConsent() }
    }

    private func recheckConsent() {
        if let pending = session.pendingRecheck { apply(.success(pending)) }
    }

    private func record(_ name: String, _ arguments: [Value]) {
        let redactor = preview?.runtime.redactor()
        eventLog.append(name: name, arguments: arguments, redact: { redactor?.value($0) })
        notifySoon()
    }

    public func clearEvents() {
        eventLog.clear()
        onChange?()
    }

    private func notifySoon() {
        guard !pendingNotify else { return }
        pendingNotify = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.pendingNotify = false
            self?.onChange?()
        }
    }

    public var stateSlots: [LoomPreviewStateSlot] {
        guard let preview, let compilation = session.compilation else { return [] }
        let redactor = preview.runtime.redactor()
        return compilation.document.state.map { slot in
            LoomPreviewStateSlot(name: slot.name, value: redactor.value(preview.runtime.value(of: slot.name) ?? .null).literal)
        }
    }

    public func setState(_ name: String, literal: String) throws {
        guard let preview, session.compilation?.document.state.contains(where: { $0.name == name }) == true,
              let value = try EditorCompilation.stateValue(literal, trust: configuration.trust) else { return }
        preview.runtime.set(name, value)
        preview.updateNow()
        onChange?()
    }

    public var treeRows: [LoomPreviewTreeRow] {
        guard let preview, let root = preview.runtime.root else { return [] }
        return EditorTreeModel.rows(root: root, limit: maxTreeRows) { element, index, depth in
            LoomPreviewTreeRow(index: index, depth: depth, kind: "\(element.kind)", identifier: element.style.id, frame: preview.renderedFrame(element),
                               layers: Self.layerCount(element), flags: EditorTreeModel.flags(element))
        }
    }

    private static func layerCount(_ element: Element) -> Int {
#if LOOM_PORTABLE
        return 0
#else
        return EditorTree.layerCount(element)
#endif
    }

    private func stopPreview() {
        if let preview {
            configuration.documentScope?.detach(preview.runtime)
            preview.runtime.stopSources()
            preview.runtime.cancelScheduledActions()
            preview.runtime.cancelPendingAwaits()
            preview.onEmit = nil
            preview.onUpdate = nil
        }
        stage(nil)
        preview = nil
        session.stopPreview()
    }

    public func release() {
        pendingCompile?.cancel()
        pendingCompile = nil
        revision += 1
        closeGate()
        stopPreview()
        session.release()
    }
}

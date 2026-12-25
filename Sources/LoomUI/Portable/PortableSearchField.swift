#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomLayoutPlans
import LoomNavigation

public final class LoomSearchField {
    public typealias State = LoomSearchFieldState
    public typealias Snapshot = LoomSearchFieldSnapshot

    public struct Style {
        public var background: LoomColor
        public var searchImage: LoomPixelImage
        public var clearImage: LoomPixelImage
        public var placeholder: String
        public var textColor: LoomColor
        public var placeholderColor: LoomColor
        public var font: LoomFont
        public var cornerRadius: CGFloat
        public var imageScale: CGFloat

        public init(background: LoomColor, searchImage: LoomPixelImage, clearImage: LoomPixelImage, placeholder: String, textColor: LoomColor, placeholderColor: LoomColor, font: LoomFont = .systemFont(ofSize: 13), cornerRadius: CGFloat = 15, imageScale: CGFloat = 2) {
            (self.background, self.searchImage, self.clearImage, self.placeholder) = (background, searchImage, clearImage, placeholder)
            (self.textColor, self.placeholderColor, self.font, self.cornerRadius, self.imageScale) = (textColor, placeholderColor, font, cornerRadius, imageScale)
        }
    }

    private final class Editor: LoomNativeControl {
        let view: LoomView
        var mountHost: LoomHost { view }
        init(_ view: LoomView) { self.view = view }
        func update(_ element: Element, theme: LoomTheme, animated: Bool) { view.theme = theme }
    }

    private final class Images: LoomImageSource {
        var images: [String: LoomPixelImage] = [:]
        func handles(_ name: String) -> Bool { name.hasPrefix("loom.search.") }

        func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
            update(images[name], false)
            return nil
        }
    }

    public private(set) var state: State = .none
    public private(set) var isResponder = false
    public private(set) var snapshot = Snapshot(state: .none, query: "", responder: false)
    public var onState: ((State, String?, Bool) -> Void)?
    public var onText: ((String) -> Void)?
    public var onResponder: ((Bool) -> Void)?
    public var onSnapshot: ((Snapshot) -> Void)?
    public var onEditCommand: ((LoomFieldCommand) -> Bool)?
    public var onCancel: (() -> Void)?
    public var onWindowDeparture: (() -> Void)?
    public var onScroll: ((LoomInputEvent) -> Void)?
    public var clearAccessibilityLabel: String?
    public var isEnabled = true
    public var hasTokens = false
    public var isLoading = false { didSet { if isLoading != oldValue { publish(animated: false) } } }
    public var isLeftOriented = false { didSet { if isLeftOriented != oldValue { publish(animated: false) } } }
    public var isClearHidden = false { didSet { if isClearHidden != oldValue { publish(animated: false) } } }
    public var tokensWidth: CGFloat = 0 { didSet { if tokensWidth != oldValue { publish(animated: false) } } }
    public var style: Style { didSet { applyStyle() } }
    public private(set) var query = ""
    public var isEmpty: Bool { query.isEmpty && !hasTokens }
    public var window: LoomViewWindow? { presentation?.window }
    public var textInput: LoomFocusTarget? { editor.view.firstTextInputResponder() }

    private let images = Images()
    private let editor: Editor
    private weak var presentation: LoomView?
    private var chrome = LoomSearchChromeState()
    private var policy: LoomRuntime?
    private var focusObservation: NSObjectProtocol?
    private var changing = false

    public init(frame: CGRect, style: Style, editorOnly: Bool = true) {
        self.style = style
        editor = Editor(LoomView(document: LoomPlans.search, context: LoomUIContext(theme: .light, localize: { $0 }, nativeControls: [.textField]), trust: .app, rendersInitially: false))
        editor.view.backgroundToken = "clear"
        editor.view.onUpdate = { [weak self] _ in self?.textChanged() }
        applyStyle()
    }

    deinit { focusObservation.map(NotificationCenter.default.removeObserver) }

    public func installEditorPolicy(_ document: Document) { policy = LoomRuntime(document: document, trust: .app) }

    public func makeLoomPresentation(document: Document) -> LoomView {
        if let presentation { return presentation }
        let view = LoomView(document: document, context: LoomUIContext(theme: .light, localize: { $0 }), images: images, trust: .app, rendersInitially: false)
        presentation = view
        (view.backgroundToken, view.acceptsFocus) = ("clear", false)
        view.media = { [weak self] element, _ in element.style.image == "search.editor" ? self?.editor : nil }
        view.hostHitTest = { [weak self, weak view] _, fallback in
            let hit = fallback()
            guard let self, let view, let hit, !model.showsText, hit === editor.view || hit.isDescendant(of: editor.view) else { return hit }
            return view
        }
        view.onHostPrimaryPointer = { [weak view] event, point in
            guard event.eventKind != .primaryDragged else { return false }
            _ = view?.handle(event.eventKind == .primaryDown ? "searchPointerDown" : "searchPointerUp", [.double(point.x), .double(point.y)])
            return false
        }
        view.onHostScrollWheel = { [weak self] event in
            guard let onScroll = self?.onScroll else { return false }
            onScroll(event)
            return true
        }
        view.onEmit = { [weak self] event, _ in
            if event == "searchClear" { self?.requestCancel() } else if event == "searchFocus" { self?.answer(.pointer) }
        }
        view.onWindowChange = { [weak self] change in if case let .attachment(window) = change { self?.follow(window) } }
        applyStyle()
        view.updateNow()
        return view
    }

    private func follow(_ window: LoomViewWindow?) {
        focusObservation.map(NotificationCenter.default.removeObserver)
        focusObservation = nil
        guard let window else {
            onWindowDeparture?()
            return answer(.windowDetached)
        }
        focusObservation = NotificationCenter.default.addObserver(forName: LoomViewWindow.didChangeFocusNotification, object: window, queue: nil) { [weak self, weak window] _ in
            guard let self else { return }
            let focused = (window?.focusTarget as? LoomViewInput)?.view === editor.view
            guard focused != isResponder else { return }
            isResponder = focused
            onResponder?(focused)
            answer(focused ? .became : .resigned)
            report()
        }
    }

    private var model: LoomSearchFieldModel { LoomSearchFieldModel(state: state, hasText: !query.isEmpty, hasTokens: hasTokens, isLoading: isLoading, isClearHidden: isClearHidden, isBare: false) }

    private func answer(_ event: LoomSearchEditorEvent) {
        switch event.answer(model, responder: isResponder, policy: policy) {
        case let .change(state, animated): change(state: state, animated: animated)
        case .refocus: focusInput()
        case .clear: setString("")
        case nil: break
        }
    }

    private func focusInput() { textInput.map { _ = window?.makeFirstResponder($0) } }

    private func report() {
        let next = Snapshot.reported(state: state, text: query, responder: isResponder)
        guard next != snapshot else { return }
        snapshot = next
        onSnapshot?(next)
    }

    private func textChanged() {
        let text = LoomSearchFieldText.query(editor.view.runtime.value(of: "query")?.asString ?? "")
        guard text != query else { return }
        query = text
        onText?(text)
        report()
        publish(animated: false)
    }

    private func applyStyle() {
        images.images = ["loom.search.icon": style.searchImage, "loom.search.clear": style.clearImage]
        let input = editor.view.runtime
        input.set("placeholder", .string(style.placeholder))
        input.set("color", .string(style.textColor.searchHex))
        input.set("size", .double(Double(style.font.pointSize)))
        publish(animated: false)
    }

    private func publish(animated: Bool) {
        guard let presentation, !changing else { return }
        func size(_ image: LoomPixelImage) -> CGSize { LoomSearchFieldGeometry.imageSize(width: image.width, height: image.height, scale: style.imageScale) }
        let layout = LoomSearchFieldLayout(size: presentation.bounds.size, placeholderSize: .zero, searchImageSize: size(style.searchImage), clearSize: size(style.clearImage),
                                           tokensWidth: tokensWidth, alignsLeft: true, bareInsets: nil)
        guard let value = chrome.update(model: model, layout: layout, isLeftOriented: true, placeholder: "", icon: "loom.search.icon", clear: "loom.search.clear",
                                        background: style.background.searchHex, radius: style.cornerRadius, spinnerColor: style.textColor.searchHex) else { return }
        _ = presentation.handle("searchChrome", [value, .bool(animated)])
    }

    public func change(state: State, animated: Bool) {
        guard state != self.state, isEnabled || state == .none else { return }
        self.state = state
        changing = true
        if state == .focus {
            focusInput()
        } else {
            if isResponder { window?.makeFirstResponder(nil) }
            setString("")
        }
        onState?(state, state == .none ? nil : query, animated)
        report()
        changing = false
        publish(animated: animated)
    }

    public func setString(_ string: String) {
        editor.view.runtime.set("query", .string(LoomSearchFieldText.singleLine(string)))
        editor.view.updateNow()
    }

    public func setSize(_ size: CGSize, animated: Bool) {
        guard let presentation, presentation.frame.size != size else { return }
        _ = presentation.handle("searchResize", [.bool(animated)])
        presentation.setFrameSize(size)
    }

    public func focus(animated: Bool = true) { if isEnabled { state == .focus ? cancelSearch() : change(state: .focus, animated: animated) } }
    public func cancel(_ animated: Bool) { change(state: .none, animated: animated) }
    public func cancelSearch() { answer(.cancel) }
    public func requestCancel() { onCancel.map { $0() } ?? cancelSearch() }
}

extension LoomColor {
    var searchHex: String {
        guard let parts = components, parts.count == 4 else { return "#00000000" }
        return "#" + parts.map { part in
            let digits = String(Int((min(1, max(0, part)) * 255).rounded()), radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
    }
}
#endif

#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

extension LoomModalMorphContext {
    static func picture(of host: LoomHost, _ rect: CGRect) -> LoomPixelImage? { LoomModalMorph.controlImage(host, rect: rect) }
    public static var current: (() -> LoomHostView?)? { sources.current.map { source in { source() as? LoomHostView } } }
    public static func consumeOwner() -> LoomHostView? { takeOwner() as? LoomHostView }
}

public extension LoomModalMorph {
    static func controlImage(_ host: LoomHost, rect: CGRect? = nil) -> LoomPixelImage? {
        guard let view = host.hostView, view.window != nil, case let shown = rect ?? view.bounds, ModalMorphCapture.hasArea(shown.size) else { return nil }
        return view.picture(in: shown)
    }

    static func controlShape(_ host: LoomHost, coverageRatio: CGFloat = 0.7) -> (radius: CGFloat, corners: LoomPlatformCorners) { (host.hostView?.cornerRadius ?? 0, host.hostView?.maskedCorners ?? .all) }
}

public extension LoomModalView {
    static var windowRedirect: ((LoomViewWindow) -> LoomViewWindow)?
    static var parentViewRedirect: ((LoomViewWindow) -> LoomHostView?)?
}

extension LoomSpinnerBinding {
    public static var presentToast: ((LoomHostWindow, Bool, @escaping () -> Void) -> (() -> Void)?)?
}

public extension LoomView {
    static func releaseActivePointerLock() { releasePointerLocks() }

    func reload(context: LoomUIContext, document: Document, bindLazyRowResources: ((LoomView) -> Void)? = nil) {
        guard runtime.document != document else {
            return update(context: context, document: document, bindLazyRowResources: bindLazyRowResources)
        }
        let field = focusedFieldId, selection = field == nil ? nil : surface.fieldSelection
        for scroll in scrolling.moves.compactMap(\.scroll) { scroll.scrollOffset.y = restingScrollOffset(of: scroll) }
        let state = LoomReloadState(runtime)
        if field != nil { fieldFocused(nil) }
        update(context: context, document: document, bindLazyRowResources: bindLazyRowResources)
        updateIfPending()
        state.hold(in: self, updateImmediately: true)
        state.restore(in: self)
        if let field, focusField(id: field) { surface.fieldSelection = selection }
    }

    static let keyFieldKeyCodes: [UInt16] = [48, 123, 124]
    static func keyModifiers(_ flags: LoomModifierFlags) -> Value { flags.names }

    @discardableResult
    func paste(_ text: String) -> Bool {
        guard runtime.document.handlers.contains(where: { $0.name == "paste" }), let id = focusedFieldId else { return false }
        return handleTaking("paste", [.string(id), .string(element(id: id)?.style.secretField.isEmpty == false ? "" : text)])
    }

    static var busyLoadingText: String { get { LoomBusyTexts.loading } set { LoomBusyTexts.loading = newValue } }
    static var busyDoneText: String { get { LoomBusyTexts.done } set { LoomBusyTexts.done = newValue } }
    static var isReplacingAppearance: Bool { LoomAppearance.isChanging }
    func announceLayoutChange(focusingFirst: Bool = false) { postLayoutChange() }
    func adoptBacking(of window: LoomViewWindow?) {}

    func mouseMoved(with event: LoomInputEvent) {
        _ = surfaceTakes(event)
        onHostPointerMove?(convert(event.locationInWindow, from: nil))
    }

    func mouseExited(with event: LoomInputEvent) {
        _ = surfaceTakes(event)
        onHostPointerMove?(nil)
    }

    func preferLayerBackedListRendering() {}

    @discardableResult
    func reveal(id: String, animated: Bool = true, flash: Bool = true) -> Bool {
        cancelPendingMinimalReveal()
        updateNow()
        return keepingRows { row in
            guard let shown = row(id), !shown.style.hidden else { return false }
            guard let scroll = LoomRevealFlashGeometry.scrollAncestor(shown) else { return true }
            settle(scroll) {
                let frame = LoomRevealFlashGeometry.revealRowFrame(shown, absoluteFrame: LoomFocusTraversal.absoluteFrame), viewport = LoomFocusTraversal.absoluteFrame(scroll)
                let step = LoomRevealRow.step(to: frame, in: scroll, viewport: viewport, scale: window?.backingScaleFactor ?? LoomRevealRuntimePlan.defaultRasterScale, shownOffset: nil)
                guard case let .jumps(target) = step else { return nil }
                return target
            }
            return true
        }
    }

    func shake(id: String, silent: Bool = false) {
        updateIfPending()
        if let root = runtime.root {
            switch LoomShakeMotion.plan(id: id, in: root, silent: silent) {
            case let .input(element, isSilent):
                if let input = slots?.control(of: element) as? LoomNativeTextInput {
                    return isSilent ? input.shake(silent: true) : input.shake()
                }
            case let .element(element, beep):
                if let input = slots?.control(of: element) as? LoomNativeTextInput {
                    return beep ? input.shake() : input.shake(silent: true)
                }
            default:
                break
            }
        }
        surface.wantShake(id, silent: silent)
    }

    func shakeWhole(id: String) {
        updateIfPending()
        LoomModalMorph.beep()
        guard let root = runtime.root, case let .whole(container, _) = LoomShakeMotion.wholePlan(id: id, in: root) else { return }
        surface.wantShakeWhole(id, silent: true)
        for host in slots?.hosts(within: container) ?? [] { host.shake(beep: false) }
    }

    func pulseFocus(id: String, since: TimeInterval) {
        updateIfPending()
        element(id: id).map { surface.pulse($0, since: since) }
    }
}

extension LoomView: LoomPendingRevealHost {
    func updateForMinimalReveal() { updateIfPending() }
    func revealMinimally(id: String, edge: LoomRevealEdge, previous: String?) {
        keepingRows { row in
            guard let shown = row(id), let scroll = LoomMinimalRevealAlignment.scroll(hiding: shown) else { return }
            let alignment = LoomMinimalRevealAlignment(row: shown, scroll: scroll, edge: edge, previous: previous.flatMap(row), presentedOffset: nil)
            settle(scroll) { alignment.nextOffset }
        }
    }

    private func keepingRows<Result>(_ body: ((String) -> Element?) -> Result) -> Result {
        let session = surface.session, kept = session.keptElements
        defer { session.keptElements = kept }
        return body { id in
            guard let row = element(id: id) ?? runtime.realizeRow(withId: id) else { return nil }
            session.keptElements.append(row)
            updateIfPending()
            return element(id: id)
        }
    }

    private func settle(_ scroll: Element, at nextOffset: () -> CGFloat?) {
        surface.stopGlide(of: scroll)
        for _ in 0..<32 {
            guard let target = nextOffset() else { break }
            self.scroll(scroll, toOffset: target, animated: false)
            updateNow(preservingScrollOffsetOf: scroll)
        }
        reportScrolling()
    }
}

enum LoomBusyTexts {
    static var loading = "Loading", done = "Done"
}
#endif

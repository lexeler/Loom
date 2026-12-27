#if LOOM_PORTABLE
import Foundation
import LoomCompiler
import LoomCore
import LoomCoreAnimation
import LoomNavigation
import LoomRenderer
import LoomUI

extension LoomColor {
    static func ink(_ ink: Ink) -> LoomColor { .loomSRGB(red: ink.r, green: ink.g, blue: ink.b, alpha: ink.a) }
}

extension LoomView {
    static func hosting(_ screen: Screen) -> LoomView {
        screen.keepsTheme = true
        let usual = makeSurface
        makeSurface = { _ in screen }
        defer { makeSurface = usual }
        let view = LoomView(document: screen.document, context: LoomUIContext(theme: .light, localize: { [weak screen] in screen?.localized($0) ?? $0 }),
                            trust: screen.runtime.trust, startsSources: false, rendersInitially: false, layoutDirection: screen.rightToLeft ? .rightToLeft : .leftToRight)
        view.backgroundToken = "clear"
        return view
    }

    static func chrome(_ document: Document, for content: Screen, state: [String: Value] = [:]) throws -> LoomView {
        let screen = try Screen(document: document, title: content.title, size: .zero, state: state, rightToLeft: content.rightToLeft, images: content.images)
        screen.paintsBackground = false
        screen.takeTheme(of: content)
        let view = hosting(screen)
        view.acceptsFocus = false
        return view
    }

    var screen: Screen? { surface as? Screen }
}

class OpenedDocument {
    let room = LoomHostView(frame: .zero)
    private(set) var screen: Screen
    private(set) var document: LoomView
    static let glide = LoomAnimationTiming(kind: .timing("easeOut"), duration: 0.2, delay: 0)
    var hasKeys: Bool { true }
    var keyView: LoomView { document }
    var isPopover: Bool { false }
    var focusesOnOpen: Bool { screen.meta("autoFocus")?.isTruthy != false && screen.meta("acceptsFocus")?.isTruthy ?? !isPopover }
    var screens: [Screen] { [screen] }
    var chrome: LoomView? { nil }
    var opens: ((String, [Value]) -> Bool)?
    var held: LoomHeldFocus?

    init(_ screen: Screen) {
        self.screen = screen
        document = .hosting(screen)
        room.addSubview(document)
        wire(screen, in: document)
    }

    func wire(_ screen: Screen, in document: LoomView) {
        document.preservesPointerFocus = { [weak self] _ in self?.hasKeys == false }
        screen.paintsBackground = false
        screen.emitted = { [weak self, weak screen] name, arguments in
            guard let self, let screen else { return false }
            return opens?(name, arguments) == true || Desktop.window(of: screen).documents?.takes(name, arguments, from: self, in: screen) == true
        }
        screen.returned = { [weak self] in _ = self?.takesReturn() }
    }

    func replace(with next: Screen) {
        let old = document
        (screen, document) = (next, .hosting(next))
        document.frame = old.frame
        room.addSubview(document, positioned: .above, relativeTo: old)
        old.removeFromSuperview()
        wire(next, in: document)
    }

    func arrange(in size: CGSize, scale: Double, time: Double) {}
    func leave(animated: Bool) {}
    func release(except next: Screen) { screen.release(except: next) }

    func takesReturn() -> Bool { screen.meta("returnKey")?.asString.map { screen.send($0) } == true }

    func stop() {
        screen.unfocus()
        screen.reportSteps()
    }

    static func length(_ key: String, _ content: Screen) -> CGFloat? { content.meta(key)?.asFiniteDouble.flatMap { $0 > 0 ? CGFloat($0) : nil } }
    static func hex(_ ink: Ink) -> Value { .string("#" + String(UInt64(ink.packed) + 0x1_0000_0000, radix: 16).dropFirst()) }
}
#endif

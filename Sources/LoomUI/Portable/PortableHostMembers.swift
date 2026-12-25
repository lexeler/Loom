#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry
import LoomNavigation

public enum LoomLiveResizeEvent {
    case began
    case ended
}

public struct LoomHostedAccessibilityList {
    public let isEnabled: () -> Bool
    public let rows: () -> [Any]
    public let supplementaryViews: () -> [LoomHostView]

    public init(isEnabled: @escaping () -> Bool = { true }, rows: @escaping () -> [Any], supplementaryViews: @escaping () -> [LoomHostView] = { [] }) {
        (self.isEnabled, self.rows, self.supplementaryViews) = (isEnabled, rows, supplementaryViews)
    }
}

public typealias LoomAccessibilitySubrole = LoomNavigation.LoomAccessibilitySubrole

public struct LoomHostAccessibility {
    public var role: String?
    public var label: String?
    public var value: Any?
    public var help: String?
    public var isSelected = false
    public var isEnabled = true
    public var actions: [(name: String, run: () -> Bool)] = []
    public var press: (() -> Bool)?
    public var showMenu: (() -> Bool)?
    public weak var parent: LoomHostView?
    public var isElement = true
    public var isFocused = false
    public var isSecure = false
    public var screenFrame: CGRect?
    public var children: [Any] = []
    public var adjust: ((_ up: Bool) -> Bool)?
    public var reveal: (() -> Bool)?
    public init() {}

    public func isWithheld(readsSensitive: Bool) -> Bool { role == "none" || role == "sensitive" && !readsSensitive }
}

func inPaintOrder<Item>(_ items: [Item], _ depth: (Item) -> CGFloat) -> [Item] {
    guard items.contains(where: { depth($0) != 0 }) else { return items }
    return items.enumerated().sorted { (depth($0.element), $0.offset) < (depth($1.element), $1.offset) }.map(\.element)
}

public extension LoomView {
    func artworkImage(source: String, scale: CGFloat) -> LoomPixelImage? {
        guard scale > 0, let artwork = element(id: source) else { return nil }
        return surface.picture(of: artwork, in: artwork.frame.offsetBy(dx: artwork.style.offsetX, dy: artwork.style.offsetY), scale: scale)
    }

    static var glideActive: Bool { LoomTraceClock.glideActive }
    static func glassPressTransform(size: CGSize, stretch: CGPoint) -> LoomTransform3D { LoomGlassTouchPlan.stretch(size: size, tracking: true, delta: stretch).transform }

    @discardableResult
    func pressGlass(id: String, transform: LoomTransform3D?, motion: LoomGlassPressMotion) -> Bool {
        guard !id.isEmpty, let desktop = surface as? LoomDesktopGlassPressSurface,
              let element = LoomExternalGlassPress.element(id: id, in: runtime.root, isCandidate: desktop.canPressGlass, hasHostedGlass: { _ in true }) else { return false }
        return desktop.pressGlass(element, transform: transform, timing: motion.desktopTiming)
    }

    func setAccessibilityParent(_ parent: LoomHostView?) { accessibility.parent = parent }
    func setAccessibilityValue(_ value: Any?) {
        let previous = accessibility.value.map { String(describing: $0) }
        accessibility.value = value
        if previous != value.map({ String(describing: $0) }) { LoomHostMotion.requestFrame() }
    }
    func setAccessibilityHelp(_ help: String?) { describe(\.help, help) }
    func setAccessibilitySelected(_ selected: Bool) { describe(\.isSelected, selected) }
    func setAccessibilityEnabled(_ enabled: Bool) { describe(\.isEnabled, enabled) }

    private func describe<Value: Equatable>(_ part: WritableKeyPath<LoomHostAccessibility, Value>, _ value: Value) {
        guard accessibility[keyPath: part] != value else { return }
        accessibility[keyPath: part] = value
        LoomHostMotion.requestFrame()
    }

    func hostedAccessibilityChildren(of parts: [Any]) -> [Any]? {
        let list = trust == .app && !usesAppKitAccessibility ? hostedAccessibilityList.flatMap { $0.isEnabled() ? $0 : nil } : nil
        func defaults() -> [Any] { list.map { $0.rows() + $0.supplementaryViews() } ?? parts }
        if let hostAccessibilityChildren { return hostAccessibilityChildren(defaults) ?? [] }
        return list == nil ? nil : defaults()
    }
    func shownOpacity(of element: Element) -> Double? { surface.shownOpacity(of: element) }
}

public extension LoomHostView {
    func isWithheldFromAccessibility(readsSensitive: Bool) -> Bool {
        var isDetached = false
        for view in sequence(first: self, next: \.viewAround) {
            let document = view as? LoomView
            if view !== self, !isDetached, document?.isAccessibilityHidden == true, document?.hostAccessibilityChildren == nil { return true }
            if let spoken = document?.accessibility, spoken.isWithheld(readsSensitive: readsSensitive) || spoken.isSecure && view !== self { return true }
            if document?.hostAccessibilityParent != nil { isDetached = true }
            guard let page = view.superview as? LoomView else { continue }
            if let element = page.element(mounting: view) {
                if LoomFocusTraversal.isWithheld(element, readsSensitive: readsSensitive) { return true }
            } else if page.runtime.root.style.accessibilityRole == "sensitive", !readsSensitive { return true }
        }
        return false
    }
}

@_spi(LoomDesktop) public extension LoomHostView {
    var viewAround: LoomHostView? {
        superview ?? (self as? LoomView)?.documentLayer.flatMap { layer in sequence(first: layer, next: \.superlayer).first { $0.keeper != nil && ($0 is LoomViewLayer || $0.superlayer == nil) }?.keeper }
    }
}

extension LoomView: LoomFrameHost {
    public var frameScreenRate: Int? { window?.frameScreen?.frameRate }
    public func showsFrames(ignoringOcclusion: Bool) -> Bool { window?.isVisible == true && !isHiddenOrHasHiddenAncestor }
    public func makeDisplayLink(_ step: @escaping (LoomFrameTick) -> Void) -> LoomDisplayLink? { window?.frameScreen?.makeDisplayLink(step) }

    public func observeFrameWindow(_ window: LoomHostWindow, _ changed: @escaping () -> Void) -> () -> Void {
        let observations = LoomHostObservations()
        for name in [LoomViewWindow.didBecomeKeyNotification, LoomViewWindow.didResignKeyNotification, LoomViewWindow.didChangeFrameScreenNotification] { observations.watch(name, of: window, changed) }
        let stop = LoomPlatformScreens.observe(changed)
        return {
            observations.stopAll()
            stop()
        }
    }
}

extension LoomHostView {
    func embeddedInHost(drawsOutsideFrame: Bool) -> LoomHost {
        if drawsOutsideFrame { masksToBounds = false }
        return self
    }
}

public extension SimpleLayer {
    func contentsAreFlipped() -> Bool { !hasFlippedSublayers }
}

public enum LoomMaterialWarmup {
    public static func warm(_ name: String, dark: Bool, behindWindow: Bool = false) {}
}

extension LoomView {
    func insetScrollers() {
        let insets = (top: scrollerInsets.top, bottom: scrollerInsets.bottom)
        guard insets.top != 0 || insets.bottom != 0 || insetsScrollers else { return }
        insetsScrollers = insets.top != 0 || insets.bottom != 0
        func inset(_ element: Element) { if element.kind == .scroll { element.hostScrollerInsets = insets } }
        inset(runtime.root)
        runtime.root.forEachDescendant(inset)
    }

    func isInactiveForPause(_ element: Element) -> Bool {
        guard pausesWhenInactive, let window, !window.isKeyWindow else { return false }
        guard let id = inactivePauseRootId else { return true }
        return sequence(first: element) { $0.layoutParent }.contains { $0.style.id == id }
    }

    func followsKeyWindow() {
        for name in [LoomViewWindow.didBecomeKeyNotification, LoomViewWindow.didResignKeyNotification] {
            guard pausesWhenInactive, let window else { windowObservations.stop(name); continue }
            windowObservations.watch(name, of: window) { [weak self] in self?.syncHostedPlayback() }
        }
    }
}

public extension LoomHostedLayer {
    var layer: SimpleLayer { mountLayer as? SimpleLayer ?? SimpleLayer() }
}

public final class LoomContentLayer {
    public var zPosition: CGFloat = 0 { didSet { if zPosition != oldValue { LoomHostMotion.requestFrame() } } }
}

public extension LoomHostView {
    var clipsToBounds: Bool {
        get { masksToBounds }
        set { masksToBounds = newValue }
    }

    enum LayerContentsRedrawPolicy { case duringViewResize }
    var layerContentsRedrawPolicy: LayerContentsRedrawPolicy {
        get { .duringViewResize }
        set {}
    }
}

public extension LoomView {
    @discardableResult
    func pressScale(_ element: Element, on: Bool) -> Bool {
        guard LoomPressFeedback.scaling(of: element, pressed: on, allowed: Self.allowsPressScaling) != .none else { return false }
        surface.press(element, on)
        return true
    }

    func setPointerRoll(_ roll: Double, reference: String) { surface.setPointerRoll(roll, reference: reference) }
    func pointerState(of id: String) -> LoomPointerState? { element(id: id).flatMap(surface.pointerState) }
    func pointerPosesChanged() { callPointerObservers() }

    @discardableResult func dragFiles(_ paths: [String]) -> Bool { surface.dragFiles(paths) }
}

public extension LoomHostedArtwork {
    func containsPointer(exposed: Bool = true) -> Bool {
        let layers = Array(sequence(first: layer, next: \.superlayer))
        guard let host, let window = host.window, let holder = layers.last?.hostView else { return false }
        let location = window.mouseLocationOutsideOfEventStream, frame = layers.reduce(layer.bounds) { $0.offsetBy(dx: $1.frame.minX, dy: $1.frame.minY) }
        guard host.convert(host.bounds, to: nil).contains(location), holder.convert(frame, to: nil).contains(location) else { return false }
        return !exposed || window.root.hitTest(location)?.isDescendant(of: host) == true
    }

    func hosted(in host: LoomHostView?) { mount(in: host) }
}

public extension LoomViewWindow {
    var colorSpace: LoomColorSpace? { LoomRasterSpace.sRGB }
}

public extension LoomColorSpace {
    var cgColorSpace: LoomColorSpace? { self }
}

public func performSublayerRemoval(_ layer: SimpleLayer, animated: Bool, duration: Double = 0.2) {
    guard animated else { return layer.removeFromSuperlayer() }
    layer.animateAlpha(from: CGFloat(layer.opacity), to: 0, duration: duration, removeOnCompletion: false) { [weak layer] _ in layer?.removeFromSuperlayer() }
}

public func delay(_ delay: Double, onQueue queue: DispatchQueue = .main, closure: @escaping () -> Void) {
    queue.asyncAfter(deadline: .now() + delay, execute: closure)
}

public enum SpoilerDust {
    private static let limit = 4000
    private static let share: CGFloat = 0.12

    public static func make() -> SimpleLayer {
        let layer = SimpleLayer()
        layer.anchorPoint = .zero
        layer.masksToBounds = true
        return layer
    }

    public static func update(_ layer: SimpleLayer, rect: CGRect, color: LoomColor) {
        let resized = layer.bounds.size != rect.size
        if layer.frame != rect { layer.frame = rect }
        guard resized || layer.contentsTint != color || layer.contents == nil else { return }
        layer.contentsTint = color
        if resized || layer.contents == nil { layer.contents = speckles([SpoilerDustPlan.wordUpdate(for: CGRect(origin: .zero, size: rect.size)).wordRect], in: rect.size, scale: layer.contentsScale) }
    }

    public static func update(_ layer: SimpleLayer, rect: CGRect, color: LoomColor, wordRects: [CGRect], birthRate: Float) {
        if layer.frame != rect { layer.frame = rect }
        layer.contentsTint = color
        layer.contents = birthRate > 0 ? speckles(wordRects, in: rect.size, scale: layer.contentsScale) : nil
    }

    public static func freeze(_ layer: SimpleLayer, _ frozen: Bool) {}

    private static func speckles(_ words: [CGRect], in size: CGSize, scale: CGFloat) -> LoomPixelImage? {
        guard let pixels = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale) else { return nil }
        let words = words.map { $0.intersection(CGRect(origin: .zero, size: size)) }.filter { $0.width > 1 && $0.height > 1 }
        guard !words.isEmpty else { return nil }
        let kept = min(1, CGFloat(limit) / (words.reduce(0) { $0 + $1.width * $1.height } * share))
        var drawing = LoomPictureDrawing(size: CGSize(width: pixels.width, height: pixels.height)), noise = LoomSpeckleNoise(seed: UInt64(pixels.width) << 32 | UInt64(pixels.height))
        for word in words {
            for _ in 0 ..< Int(word.width * word.height * share * kept) {
                let x = word.minX + noise.next() * (word.width - 1), y = word.minY + noise.next() * (word.height - 1)
                drawing.fill(CGRect(x: x * scale, y: CGFloat(pixels.height) - (y + 1) * scale, width: scale, height: scale), LoomColor(red: 1, green: 1, blue: 1, alpha: 0.35 + 0.65 * noise.next()))
            }
        }
        return drawing.image()
    }
}

private struct LoomSpeckleNoise {
    private var state: UInt64
    init(seed: UInt64) { state = seed | 1 }

    mutating func next() -> CGFloat {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return CGFloat(state % 65_536) / 65_536
    }
}
#endif

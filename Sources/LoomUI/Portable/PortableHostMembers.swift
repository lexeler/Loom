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
    public init() {}
}

func inPaintOrder<Item>(_ items: [Item], _ depth: (Item) -> CGFloat) -> [Item] {
    guard items.contains(where: { depth($0) != 0 }) else { return items }
    return items.enumerated().sorted { (depth($0.element), $0.offset) < (depth($1.element), $1.offset) }.map(\.element)
}

public extension LoomView {
    static var glideActive: Bool { LoomTraceClock.glideActive }
    static func glassPressTransform(size: CGSize, stretch: CGPoint) -> LoomTransform3D {
        let press = LoomGlassTouchPlan.stretch(size: size, tracking: true, delta: stretch)
        var transform = LoomTransform3D.identity
        (transform.m11, transform.m22, transform.m41, transform.m42) = (CGFloat(press.scaleX), CGFloat(press.scaleY), CGFloat(press.tx), CGFloat(press.ty))
        return transform
    }

    @discardableResult
    func pressGlass(id: String, transform: LoomTransform3D?, motion: LoomGlassPressMotion) -> Bool { false }

    func setAccessibilityParent(_ parent: LoomHostView?) { accessibility.parent = parent }
    func setAccessibilityLabel(_ label: String?) { accessibility.label = label }
    func setAccessibilityValue(_ value: Any?) { accessibility.value = value }
    func setAccessibilityHelp(_ help: String?) { accessibility.help = help }
    func setAccessibilitySelected(_ selected: Bool) { accessibility.isSelected = selected }
    func setAccessibilityEnabled(_ enabled: Bool) { accessibility.isEnabled = enabled }
    func shownOpacity(of element: Element) -> Double? { element.style.opacity }
}

extension LoomView: LoomFrameHost {
    public var frameScreenRate: Int? { nil }
    public func showsFrames(ignoringOcclusion: Bool) -> Bool { window?.isVisible == true && !isHiddenOrHasHiddenAncestor }
    public func makeDisplayLink(_ step: @escaping (LoomFrameTick) -> Void) -> LoomDisplayLink? { nil }

    public func observeFrameWindow(_ window: LoomHostWindow, _ changed: @escaping () -> Void) -> () -> Void {
        let observations = LoomHostObservations()
        for name in [LoomViewWindow.didBecomeKeyNotification, LoomViewWindow.didResignKeyNotification] { observations.watch(name, of: window, changed) }
        return { observations.stopAll() }
    }
}

public extension SimpleLayer {
    func contentsAreFlipped() -> Bool { true }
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

public extension LoomHostedArtwork {
    var colorSpace: LoomColorSpace { LoomRasterSpace.sRGB }
    func hosted(in host: LoomHostView?) { mount(in: host) }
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
        if resized || layer.contents == nil { layer.contents = speckles(rect.size, scale: layer.contentsScale) }
    }

    public static func freeze(_ layer: SimpleLayer, _ frozen: Bool) {}

    private static func speckles(_ size: CGSize, scale: CGFloat) -> LoomPixelImage? {
        guard let pixels = LoomRuntimeLimits.bitmap(width: size.width, height: size.height, scale: scale) else { return nil }
        let word = SpoilerDustPlan.wordUpdate(for: CGRect(origin: .zero, size: size)).wordRect
        guard word.width > 1, word.height > 1 else { return nil }
        var drawing = LoomPictureDrawing(size: CGSize(width: pixels.width, height: pixels.height)), noise = LoomSpeckleNoise(seed: UInt64(pixels.width) << 32 | UInt64(pixels.height))
        for _ in 0 ..< min(limit, Int(word.width * word.height * share)) {
            let x = word.minX + noise.next() * (word.width - 1), y = word.minY + noise.next() * (word.height - 1)
            drawing.fill(CGRect(x: x * scale, y: y * scale, width: scale, height: scale), LoomColor(red: 1, green: 1, blue: 1, alpha: 0.35 + 0.65 * noise.next()))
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

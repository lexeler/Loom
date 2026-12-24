import CLoomHost
import Foundation
import LoomCompiler
import LoomCore
#if os(Linux) || os(Windows)
import LoomNavigation
import LoomUI

extension Palette {
    init(_ theme: LoomTheme) throws {
        try self.init(file: nil, name: theme.isDark ? "Night" : "Day")
        adopt(theme.colors.compactMapValues(Ink.init), fonts: theme.fontSizes)
    }
}

extension Ink {
    init?(_ color: LoomColor) {
        guard let parts = color.components, parts.count == 4 else { return nil }
        self.init(Double(parts[0]), Double(parts[1]), Double(parts[2]), Double(parts[3]))
    }

    var text: String { "#" + String(UInt64(packed) + 0x1_0000_0000, radix: 16).dropFirst() }
}

extension Images {
    func wear(_ theme: LoomTheme) {
        wear(icons: theme.icons, pictures: theme.images.map { images in
            { name in
                guard let image = images(name) else { return nil }
                let row = image.width * 4
                let pixels = image.bytesPerRow == row && image.pixels.count == row * image.height ? image.pixels
                    : (0..<image.height).flatMap { image.pixels[$0 * image.bytesPerRow..<$0 * image.bytesPerRow + row] }
                return (pixels, image.width, Double(max(1, theme.imageScale ?? System.backingScale)))
            }
        })
    }
}

extension Screen: LoomViewSurface {
    convenience init(_ request: LoomViewSurfaceRequest) throws {
        try self.init(document: request.document, title: request.document.title, size: .zero, state: request.state, rightToLeft: LoomNavigationStage.rightToLeft,
                      palette: Palette(request.context.theme), libraries: request.context.libraries, trust: request.trust, fallback: request.environment)
        maximumElements = request.context.maximumElements
        paintsBackground = false
        keepsTheme = true
        images.wear(request.context.theme)
        images.hostHandles = { [weak self] name in self?.hostingView?.images?.handles(name) == true }
        images.hostSize = { [weak self] name in
            guard let view = self?.hostingView else { return nil }
            let scale = max(1, view.theme.imageScale ?? view.window?.backingScaleFactor ?? System.backingScale)
            return view.images?.imageSize(name, scale: scale)
        }
    }

    var measuresText: Bool { Desktop.drawsFrames }

    func focusInput(_ element: Element) -> Bool { !element.style.disabled && focus(element, selectAll: false) }

    func releasePointerLock() { PointerLock.end(on: self) }

    func showInputCaptureHint() {
        captureHintStart = clock.now
        loom_host_redraw()
    }

    func wear(_ theme: LoomTheme) {
        images.wear(theme)
        if let palette = try? Palette(theme) { wear(palette) }
        loom_host_redraw()
    }

    var hostingView: LoomView? { host as? LoomView }

    var measuresMedia: LoomNativeControlMeasure? {
        get { hostMeasure }
        set {
            hostMeasure = newValue
            let measure = newValue
            type.measureChild = measure.map { measure in { measure($0, $1.width) } }
        }
    }

    func conceal(_ element: Element, _ hidden: Bool) { painter.conceal(element, hidden) }

    private func hostedText(_ spans: Value) -> HostedText? {
        guard let found = hostingView?.hostText(spans) else { return nil }
        if let known = hostedTexts[found.id], known.generation == found.generation { return known }
        if hostedTexts.count >= Self.hostedTextLimit { hostedTexts = [:] }
        let made = HostedText(found.layout, generation: found.generation, palette: painter.palette)
        hostedTexts[found.id] = made
        return made
    }

    func reveal(_ element: Element, animated: Bool) -> Bool {
        reveal(element)
        loom_host_redraw()
        return true
    }

    func scroll(_ event: LoomInputEvent, at point: CGPoint) -> Bool {
        scroll(point, dx: Double(event.scrollingDeltaX), dy: Double(event.scrollingDeltaY), precise: event.hasPreciseScrollingDeltas)
    }

    func report(to view: LoomRuntimeDelegate) {
        host = view
        hostFocus = { [weak self] in self?.hostingView?.fieldFocused($0) }
        type.hostedText = { [weak self] in self?.hostedText($0) }
        images.host = { [weak self] name, size in self?.hostingView.flatMap { Desktop.stage?.picture(name, size, of: $0) } }
        emitted = { [weak self, weak view] name, arguments in
            guard let self, let view else { return false }
            view.loomRuntime(self.runtime, emitted: name, args: arguments)
            return true
        }
        needsFlush = { [weak self, weak view] in
            if let self { view?.loomRuntimeNeedsFlush(self.runtime) }
        }
    }
}

final class DesktopStage {
    private final class Input: LoomInputEvent {
        var eventKind: LoomEventKind
        weak var eventWindow: LoomHostWindow?
        var eventPhase: LoomEventPhase = []
        var eventMomentum: LoomEventPhase = []
        var eventModifiers: LoomModifierFlags = []
        var rawScrollDelta: (x: Double, y: Double, count: Int) = (0, 0, 0)
        let timestamp = LoomHostMotion.now()
        let locationInWindow: CGPoint
        let eventNumber = 0, clickCount = 0
        let deltaX: CGFloat = 0, deltaY: CGFloat = 0
        var scrollingDeltaX: CGFloat = 0, scrollingDeltaY: CGFloat = 0
        let hasPreciseScrollingDeltas = true, isDirectionInvertedFromDevice = true
        let magnification: CGFloat = 0, rotation: Float = 0
        var keyCode: UInt16 = 0
        let isARepeat = false
        var characters: String?
        var charactersIgnoringModifiers: String? { characters }

        init(_ kind: LoomEventKind, in window: LoomViewWindow, at point: CGPoint) {
            (eventKind, eventWindow, locationInWindow) = (kind, window, point)
        }
    }

    private static let chrome = Result { try LoomCompiler.compile(source) }
    private static let source = """
    meta background = "clear"
    state views = []
    ZStack(alignment: .topLeading) {
        for view in views key view.id {
            ZStack(alignment: .topLeading) {
                if view.fill != "" { Rect().fill(view.fill).frame(width: view.width, height: view.height).margin(leading: view.left, top: view.top).accessibility(role: "none") }
                if view.picture != "" { Image(view.picture).tint(view.tint).frame(width: view.pictureWidth, height: view.pictureHeight).margin(leading: view.left + view.pictureX, top: view.top + view.pictureY).accessibility(role: "none") }
                if view.hosts { Media(view.id).frame(width: view.width, height: view.height).margin(leading: view.left, top: view.top) }
            }.frame(width: view.clipWidth, height: view.clipHeight).cornerRadius(view.radius).clip().opacity(view.opacity).margin(leading: view.x, top: view.y)
        }
    }.fillWidth().fillHeight()
    """

    private final class Picture {
        let id = loom_image_create()
        private(set) weak var shown: LoomPixelImage?

        func show(_ image: LoomPixelImage) {
            guard shown !== image else { return }
            shown = image
            var pixels: [UInt8] = []
            pixels.reserveCapacity(image.width * image.height * 4)
            for row in 0..<image.height {
                for at in stride(from: row * image.bytesPerRow, to: row * image.bytesPerRow + image.width * 4, by: 4) {
                    pixels.append(image.pixels[at + 2])
                    pixels.append(image.pixels[at + 1])
                    pixels.append(image.pixels[at])
                    pixels.append(image.pixels[at + 3])
                }
            }
            _ = loom_image_show(id, UInt32(image.width), UInt32(image.height), pixels, pixels.count)
        }

        deinit { loom_image_close(id) }
    }

    private struct Asked: Hashable {
        let source: ObjectIdentifier
        let name: String
        let width: Int
        let height: Int
        let scale: Int
    }

    private final class Loaded {
        let source: LoomImageSource
        var picture: Picture?
        var request: LoomImageRequest?
        var turn = 0

        init(_ source: LoomImageSource) { self.source = source }

        deinit { request?.cancel() }
    }

    private struct Placed {
        let id: String
        let fill: LoomColor
        let document: LoomView?
        var picture: SimpleLayer?
        var pictureFrame: CGRect?
        var pane: PlacedPane?
        let frame: CGRect
        let clip: CGRect
        let radius: CGFloat
        let opacity: Double
    }

    let window: LoomViewWindow
    let screen: Screen
    private var hosted: [String: Screen] = [:]
    private var pictures: [String: Picture] = [:]
    private var loaded: [Asked: Loaded] = [:]
    private var turn = 0
    private var order: [LoomView] = []
    private var shown: Value?
    private var scrolling = false
    private var isActive = false
    private var cancelRest: () -> Void = {}
    private var panes: [ObjectIdentifier: PlacedPane] = [:]

    init(_ window: LoomViewWindow, title: String) throws {
        self.window = window
        screen = try Screen(document: Self.chrome.get(), title: title, size: window.root.frame.size, state: [:])
        screen.embedded = { [weak self] in self?.hosted[$0] }
        screen.keyScreen = { [weak self] in self?.keyScreen }
        screen.images.host = { [weak self] name, _ in self?.pictures[name].map { HostPicture(id: $0.id) } }
    }

    deinit { panes.values.forEach { $0.unplace() } }

    static func install() {
        LoomView.makeSurface = { request in
            do {
                return try Screen(request)
            } catch {
                Log.warn("\(error)")
                return nil
            }
        }
        if LoomPictureBackends.current == nil { LoomPictureBackends.current = PicturePixels() }
        if let palette = try? Palette(file: nil, name: "Day") { LoomTextShapers.current = LabelShaper(palette) }
        LoomHostMotion.now = { (GlassHost.capturing ? 0 : LoomHostClock.now) + Desktop.ahead }
        LoomHostMotion.onNeedsFrame = { loom_host_redraw() }
        LoomView.releasePointerLocks = { PointerLock.end() }
    }

    func show() {
        Desktop.stage = self
        Desktop.begin(with: Desktop.Layer(document: screen, card: nil))
        Desktop.back = { [weak self] in self?.takesKey("escape", modifiers: 0) ?? false }
    }

    private var keyScreen: Screen? {
        if let view = window.focusTarget as? LoomView ?? (window.focusTarget as? LoomViewInput)?.view, view.window === window { return view.surface as? Screen }
        return order.last { $0.acceptsFocus && !$0.passesThroughUnpainted && $0.superview?.isHidden == false }?.surface as? Screen
    }

    private func follow(_ size: CGSize) {
        guard window.root.frame.size != size else { return }
        if arranged {
            window.inLiveResize = true
            resizeEnd?.cancel()
            let end = DispatchWorkItem { [weak self] in self?.window.inLiveResize = false }
            resizeEnd = end
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.resizePause, execute: end)
        }
        window.root.frame.size = size
    }

    func arrange(in size: CGSize, scale: Double, time: Double) {
        defer { arranged = true }
        window.backingScaleFactor = CGFloat(scale)
        SimpleLayer.screenScale = CGFloat(scale)
        follow(size)
        let input = LoomPortableInput.shared
        (input.isActive, input.reducesMotion) = (Screen.isWindowActive(), LoomStandardLibrary.reduceMotion)
        LoomHostMotion.advance(to: LoomHostMotion.now())
        for view in order { view.advanceScrolling() }
        LoomView.updateWaiting()
        follow(active: Screen.isWindowActive())
        var placed: [Placed] = []
        collect(window.root, at: .zero, clip: CGRect(origin: .zero, size: size), radius: 0, opacity: 1, into: &placed)
        place(placed.compactMap { item in item.pane.map { ($0, item.frame, item.clip) } }, scale: CGFloat(scale))
        hosted = [:]
        order = []
        var drawn: [String: Picture] = [:]
        let views = placed.map { item -> Value in
            let id = item.id
            var hosts = false, pictureFrame = CGRect.zero
            if let layer = item.picture, let image = layer.picture, let frame = item.pictureFrame {
                let picture = pictures[id] ?? Picture()
                picture.show(image)
                drawn[id] = picture
                pictureFrame = frame
            }
            if let view = item.document {
                view.updateIfPending()
                if view.paintsDocument, let surface = view.surface as? Screen {
                    surface.passesThroughNonInteractive = view.passesThroughUnpainted || view.passesThroughNonInteractive
                    surface.routesKeys = view.routesKeys
                    surface.routesShortcutKeys = view.routesShortcutKeys
                    surface.isAccessibilityHidden = view.isAccessibilityHidden
                    hosted[id] = surface
                    order.append(view)
                    hosts = true
                }
            }
            let ink = Ink(item.fill) ?? .clear
            func number(_ value: CGFloat) -> Value { .double(Double(value)) }
            return .record([
                "id": .string(id), "hosts": .bool(hosts), "fill": .string(ink.a > 0 ? ink.text : ""), "opacity": .double(item.opacity), "radius": number(item.radius),
                "x": number(item.clip.minX), "y": number(item.clip.minY), "clipWidth": number(item.clip.width), "clipHeight": number(item.clip.height),
                "picture": .string(drawn[id] == nil ? "" : id), "tint": item.picture?.contentsTint.flatMap(Ink.init).map { .string($0.text) } ?? .null,
                "pictureX": number(pictureFrame.minX), "pictureY": number(pictureFrame.minY), "pictureWidth": number(pictureFrame.width), "pictureHeight": number(pictureFrame.height),
                "left": number(item.frame.minX - item.clip.minX), "top": number(item.frame.minY - item.clip.minY), "width": number(item.frame.width), "height": number(item.frame.height),
            ])
        }
        pictures = drawn
        turn += 1
        loaded = loaded.filter { turn - $0.value.turn < Self.keptTurns }
        screen.nested = screen.nested.filter { entry in hosted[entry.key] === entry.value }
        let next = Value.list(views)
        if shown != next {
            shown = next
            screen.show(["views": next])
        }
        if LoomHostMotion.isRunning { loom_host_redraw() }
    }

    private func place(_ next: [(pane: PlacedPane, frame: CGRect, clip: CGRect)], scale: CGFloat) {
        guard !next.isEmpty || !panes.isEmpty else { return }
        let before = panes
        panes = Dictionary(next.map { (ObjectIdentifier($0.pane), $0.pane) }, uniquingKeysWith: { first, _ in first })
        for (id, pane) in before where panes[id] == nil { pane.unplace() }
        func pixels(_ rect: CGRect) -> CGRect { CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale) }
        for (pane, frame, clip) in next { pane.place(pixels(frame), clip: pixels(clip), in: Desktop.window.id) }
    }

    func follow(active: Bool) {
        defer { isActive = active }
        if active, !isActive { (window.focusTarget as? PlacedPane)?.takeFocus(step: 0) }
    }

    private func entersPane(back: Bool) -> Bool {
        guard keyScreen?.focused == nil, let pane = window.focusTarget as? PlacedPane ?? order(of: window.root).first(where: { panes[ObjectIdentifier($0)] != nil }) else { return false }
        pane.takeFocus(step: back ? -1 : 1)
        return true
    }

    private func order(of view: LoomHostView) -> [PlacedPane] { (view as? PlacedPane).map { [$0] } ?? view.subviews.flatMap(order) }

    private func collect(_ view: LoomHostView, at origin: CGPoint, clip: CGRect, radius: CGFloat, opacity: Double, into placed: inout [Placed]) {
        let frame = view.shownFrame.offsetBy(dx: origin.x, dy: origin.y), opacity = opacity * view.shownOpacity
        guard !view.isHidden, opacity > 0 else { return }
        let radius = view.cornerRadius > 0 ? view.cornerRadius : radius
        let own = frame.intersection(clip)
        if !own.isNull, own.width > 0, own.height > 0 {
            placed.append(Placed(id: Self.id(view), fill: view.shownColor, document: view as? LoomView, pane: view as? PlacedPane, frame: frame, clip: own, radius: own == frame ? radius : 0, opacity: opacity))
        }
        let inner = view.masksToBounds ? own : clip
        guard !inner.isNull else { return }
        if let view = view as? LoomLayerView { collect(view.hosted, at: frame.origin, clip: inner, radius: 0, opacity: opacity, into: &placed) }
        for child in view.paintedSubviews { collect(child, at: frame.origin, clip: inner, radius: inner.size == child.frame.size ? radius : 0, opacity: opacity, into: &placed) }
    }

    private static let keptTurns = 120
    private static let resizePause = 0.25
    private var arranged = false
    private var resizeEnd: DispatchWorkItem?

    func picture(_ name: String, _ size: CGSize, of view: LoomView) -> HostPicture? {
        guard let source = view.images, source.handles(name) else { return nil }
        let scale = window.backingScaleFactor
        let asked = Asked(source: ObjectIdentifier(source), name: source.contentIdentity(name), width: Int(size.width.rounded()), height: Int(size.height.rounded()), scale: Int((scale * 100).rounded()))
        if let known = loaded[asked] {
            known.turn = turn
            return known.picture.map { HostPicture(id: $0.id, scale: Double(max(1, scale))) }
        }
        let entry = Loaded(source)
        entry.turn = turn
        loaded[asked] = entry
        entry.request = source.loadImage(name, size: size, scale: scale) { [weak entry] image, _ in
            let show = {
                guard let entry else { return }
                entry.picture = image.map { image in
                    let picture = entry.picture ?? Picture()
                    picture.show(image)
                    return picture
                }
                loom_host_redraw()
            }
            if Thread.isMainThread { show() } else { DispatchQueue.main.async(execute: show) }
        }
        return entry.picture.map { HostPicture(id: $0.id, scale: Double(max(1, scale))) }
    }

    private static func id(_ object: AnyObject) -> String { "view\(UInt(bitPattern: ObjectIdentifier(object)))" }

    private func collect(_ layer: SimpleLayer, at origin: CGPoint, scale outer: CGSize = CGSize(width: 1, height: 1), clip: CGRect, radius: CGFloat, opacity: Double, into placed: inout [Placed]) {
        func scaled(_ rect: CGRect, _ scale: CGSize) -> CGRect { CGRect(x: rect.minX * scale.width, y: rect.minY * scale.height, width: rect.width * scale.width, height: rect.height * scale.height) }
        let frame = scaled(layer.shownFrame, outer).offsetBy(dx: origin.x, dy: origin.y), opacity = opacity * layer.shownOpacity
        let scale = CGSize(width: outer.width * layer.shownScale.width, height: outer.height * layer.shownScale.height), picture = layer.pictureFrame.map { scaled($0, scale) }
        guard !layer.isHidden, opacity > 0 else { return }
        let radius = layer.cornerRadius > 0 ? layer.cornerRadius : radius, own = frame.intersection(clip)
        let shown = layer.masksToBounds || picture.map { CGRect(origin: .zero, size: frame.size).insetBy(dx: -0.01, dy: -0.01).contains($0) } != false ? own : clip
        if !shown.isNull, shown.width > 0, shown.height > 0, layer.picture != nil || (layer.backgroundColor?.alpha ?? 0) > 0 {
            placed.append(Placed(id: Self.id(layer), fill: layer.backgroundColor ?? .clear, document: nil, picture: layer, pictureFrame: picture, frame: frame, clip: shown, radius: shown == frame ? radius : 0, opacity: opacity))
        }
        let inner = layer.masksToBounds ? own : clip
        guard !inner.isNull else { return }
        if let host = (layer as? LoomLayerHostRootLayer)?.host { collect(host.view, at: frame.origin, clip: inner, radius: 0, opacity: opacity, into: &placed) }
        for child in layer.paintedSublayers { collect(child, at: frame.origin, scale: scale, clip: inner, radius: 0, opacity: opacity, into: &placed) }
    }

    func takesKey(_ name: String, modifiers: UInt32) -> Bool {
        if name == "tab", modifiers & 14 == 0, entersPane(back: modifiers & 1 != 0) { return true }
        guard let code = LoomKeyNames.code(of: name) else { return false }
        let event = Input(.keyDown, in: window, at: window.mouseLocationOutsideOfEventStream)
        event.keyCode = code
        if name.count == 1 { event.characters = modifiers & 1 != 0 ? name.uppercased() : name }
        event.eventModifiers = Self.modifiers(modifiers)
        return window.send(event)
    }

    private static func modifiers(_ flags: UInt32) -> LoomModifierFlags {
        var result: LoomModifierFlags = []
        for (bit, flag) in [(1, .shift), (2, .control), (4, .option), (8, .command)] as [(UInt32, LoomModifierFlags)] where flags & bit != 0 { result.insert(flag) }
        return result
    }

    func takesMouse(_ kind: UInt32, _ p: CGPoint, button: UInt32) -> Bool {
        guard kind < 3 else { return false }
        if kind == 1, window.focusTarget is PlacedPane { window.makeFirstResponder(nil) }
        let kinds: [LoomEventKind] = button == 1 && kind > 0 ? [.moved, .secondaryDown, .secondaryUp] : [.moved, .primaryDown, .primaryUp]
        return window.send(Input(kinds[Int(kind)], in: window, at: p))
    }

    func takesScroll(_ p: CGPoint, dx: Double, dy: Double) -> Bool {
        let began = !scrolling
        scrolling = true
        cancelRest()
        if Screen.endsScrollAtRest { cancelRest = screen.clock.schedule(screen.scrollRouter.gestureTimeout) { [weak self] in _ = self?.endScroll(.ended) } }
        return send(began ? .began : .changed, p, dx: dx, dy: dy)
    }

    func endScroll(_ phase: LoomEventPhase) -> Bool {
        guard scrolling else { return false }
        scrolling = false
        cancelRest()
        let swiping = window.router.isSwiping
        _ = send(phase, window.mouseLocationOutsideOfEventStream, dx: 0, dy: 0)
        return swiping
    }

    private func send(_ phase: LoomEventPhase, _ p: CGPoint, dx: Double, dy: Double) -> Bool {
        let event = Input(.scroll, in: window, at: p)
        event.eventPhase = phase
        (event.scrollingDeltaX, event.scrollingDeltaY) = (CGFloat(dx), CGFloat(dy))
        return window.send(event)
    }
}
#else
final class DesktopStage {
    func arrange(in _: CGSize, scale _: Double, time _: Double) {}
    func takesKey(_: String, modifiers _: UInt32) -> Bool { false }
    func takesMouse(_: UInt32, _: CGPoint, button _: UInt32) -> Bool { false }
    func takesScroll(_: CGPoint, dx _: Double, dy _: Double) -> Bool { false }
    func endScroll(_: LoomEventPhase) -> Bool { false }
}
#endif

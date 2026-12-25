import CLoomHost
import Foundation
import LoomCore
import LoomNavigation
import LoomUI

final class HostWindow: LoomRenderWindow {
    let id: UInt32
    var screen: Screen? {
        didSet {
            guard let oldValue, oldValue !== screen else { return }
            oldValue.cancelPinch()
            if let shown = leaving == nil ? screen : layers.last?.screen { Desktop.retitle(shown.title) }
            if let flights = oldValue.flights { screen?.take(flights) }
        }
    }
    var layers: [Desktop.Layer] = [] { didSet { Desktop.layersChanged?() } }
    var leaving: Page?
    var movesByBackground = false
    var backSwipe = BackSwipe()
    var popoverPointer: Card.Pointer?
    var back: (() -> Bool)?
    var stage: DesktopStage? { didSet { withExtendedLifetime(oldValue) {} } }
    var announcements = Announcements()
    var size = CGSize.zero
    var place: WindowPlace?
    var placeChanged: ((WindowPlace) -> Void)?
    var wasClosed: (() -> Void)?

    #if LOOM_PORTABLE
    private(set) lazy var frames = LoomWindowFrames(now: { LoomHostMotion.now() }) { [weak self] wait in
        guard let self else { return }
        perform { if Desktop.frameHost.selected() == self.id { Desktop.frameHost.link(wait) } }
    }
    #endif

    init(id: UInt32) {
        self.id = id
        if id == 0 { (RenderWindows.all, RenderWindows.current) = ([self], self) }
    }

    var isFullScreen: Bool? { place.map { $0.state == .fullScreen } }
    func retitle(_ title: String) { Desktop.retitle(title) }
    func shield(_ isShielded: Bool) { Desktop.shield(isShielded) }
    func dragFiles(_ paths: [String], from screen: Screen, picture: () -> (FlightPicture, CGRect)?) -> Bool { Desktop.dragFiles(paths, from: screen, picture: picture) }

    var flights: Flights? { screen?.flights }
    var shown: [Screen] { ([screen, leaving?.window] + (leaving?.documents ?? []) + layers.flatMap { [$0.screen] + $0.documents }).compactMap { $0 } }

    func perform<T>(_ work: () throws -> T) rethrows -> T {
        let current = Desktop.window, selected = loom_host_select_window(id)
        Desktop.window = self
        defer {
            _ = loom_host_select_window(selected)
            Desktop.window = current
        }
        return try work()
    }

    func open(_ title: String, size: CGSize, at place: WindowPlace?, minimumSize: CGSize?) {
        start(at: place, minimumSize: minimumSize)
        loom_host_open_window(id, title, Float(size.width), Float(size.height))
    }

    func close() {
        guard Desktop.windows[id] === self else { return }
        loom_host_close_window(id)
    }

    func ended() {
        PointerLock.end(in: self)
        screen?.letGoOfFiles()
        flights?.end()
        for layer in layers.reversed() {
            layer.leave()
        }
        (leaving, screen, layers, back, stage) = (nil, nil, [], nil, nil)
        Desktop.leaves(self)
    }
}

extension Desktop {
    static let main = HostWindow(id: 0)
    static var windows: [UInt32: HostWindow] = [0: main] {
        didSet {
            RenderWindows.all = Array(windows.values)
            layersChanged?()
        }
    }
    static var window = main { didSet { RenderWindows.current = window } }
    private static var lastWindow: UInt32 = 0

    static var screen: Screen? {
        get { window.screen }
        set { window.screen = newValue }
    }
    static var layers: [Layer] {
        get { window.layers }
        set { window.layers = newValue }
    }
    static var back: (() -> Bool)? {
        get { window.back }
        set { window.back = newValue }
    }
    static var stage: DesktopStage? {
        get { window.stage }
        set { window.stage = newValue }
    }
    static var size: CGSize {
        get { window.size }
        set { window.size = newValue }
    }

    static func window(of document: Screen) -> HostWindow { windows.values.first { $0.shown.contains { $0 === document } } ?? window }

    @discardableResult
    static func openWindow(_ document: Screen, at place: WindowPlace? = nil, minimumSize: CGSize? = nil) throws -> HostWindow {
        let made = try makeWindow { $0.screen = try start(with: document) }
        made.open(document.title, size: made.screen?.initialSize ?? document.initialSize, at: place, minimumSize: minimumSize)
        return made
    }

    static func makeWindow(_ fill: (HostWindow) throws -> Void) rethrows -> HostWindow {
        lastWindow += 1
        let made = HostWindow(id: lastWindow)
        try made.perform { try fill(made) }
        windows[made.id] = made
        return made
    }

    static func followWindows() {
        loom_host_on_place { Desktop.window.moved(to: WindowPlace($0)) }
        loom_host_on_corner { Desktop.window.stands(at: CGPoint(x: Double($0), y: Double($1))) }
        loom_host_on_window({ id in
            if let next = Desktop.windows[id] { Desktop.window = next }
        }, { id in
            guard let closed = Desktop.windows[id] else { return }
            closed.ended()
            closed.wasClosed?()
            if id != 0 { Desktop.windows[id] = nil }
            LeftTimers.stop()
        })
    }
}

#if LOOM_PORTABLE
extension HostWindow {
    var isHidden: Bool { Desktop.isHidden(id) }
    var isOccluded: Bool { isHidden }
    var frameScreen: LoomFrameScreen? { Desktop.drivesFrames ? frames : nil }
    private var takesFocus: Bool { (stage?.window as? LoomPresentedWindow)?.canBecomeKey != false }
    fileprivate var frontOrder: (Int, Int, UInt32) { (isHidden ? 1 : 0, takesFocus ? 0 : 1, id) }
}

extension Desktop {
    static weak var front: HostWindow? { didSet { if front !== oldValue { LoomWindowFrames.currentChanged() } } }

    static var drivesFrames = false {
        didSet {
            LoomWindowFrames.current = { drivesFrames ? stepping?.frames : nil }
            LoomWindowFrames.currentChanged()
        }
    }

    static var isHidden: (UInt32) -> Bool = loom_window_hidden
    static var frameHost = FrameHost()
    private static weak var stepped: HostWindow?

    struct FrameHost {
        var selected: () -> UInt32 = { loom_host_select_window(Desktop.window.id) }
        var link: (Double) -> Void = loom_host_link
        var refresh: () -> Double = loom_host_refresh
        var drawing: () -> Void = loom_host_drawing
    }

    fileprivate static func nextFront(after window: HostWindow) -> HostWindow? {
        windows.values.filter { $0 !== window && $0.screen != nil }.min { $0.frontOrder < $1.frontOrder }
    }

    static var stepping: HostWindow? {
        guard let front, front.isHidden, let next = nextFront(after: front), !next.isHidden else { return front }
        return next
    }

    static func stepFrames() {
        guard drivesFrames else { return }
        if front == nil || Screen.isWindowActive() { front = window }
        if stepping !== stepped {
            stepped = stepping
            LoomWindowFrames.currentChanged()
        }
        guard window.frames.isRunning else { return }
        window.frames.step(at: LoomHostMotion.now(), refresh: frameHost.refresh())
        frameHost.drawing()
    }

    static func leaves(_ window: HostWindow) {
        if front === window { front = nextFront(after: window) }
    }
}
#else
extension Desktop {
    static var drivesFrames = false
    static func stepFrames() {}
    static func leaves(_: HostWindow) {}
}
#endif

import CLoomHost
import Foundation
import LoomCore
import LoomGeometry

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
    var stage: DesktopStage?
    var size = CGSize.zero
    var percent = LoomWindowScalePlan.defaultPercent {
        didSet { loom_host_scale_window(id, Float(interfaceScale)) }
    }
    var place: WindowPlace?
    var placeChanged: ((WindowPlace) -> Void)?

    init(id: UInt32) {
        self.id = id
        if id == 0 { (RenderWindows.all, RenderWindows.current) = ([self], self) }
    }

    var isFullScreen: Bool? { place.map { $0.state == .fullScreen } }
    func retitle(_ title: String) { Desktop.retitle(title) }
    func dragFiles(_ paths: [String], from screen: Screen) -> Bool { Desktop.dragFiles(paths, from: screen) }

    var interfaceScale: CGFloat { LoomInterfaceScale(percent: percent, backing: 1).factor }
    func grid(density: CGFloat) -> LoomInterfaceScale { LoomInterfaceScale(percent: percent, backing: density / interfaceScale) }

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
        lastWindow += 1
        let made = HostWindow(id: lastWindow)
        try made.perform { made.screen = try start(with: document) }
        windows[made.id] = made
        let size = made.screen?.initialSize ?? document.initialSize
        made.start(at: place, minimumSize: minimumSize)
        loom_host_open_window(made.id, document.title, Float(size.width), Float(size.height))
        return made
    }

    static func followWindows() {
        loom_host_on_place { Desktop.window.moved(to: WindowPlace($0)) }
        loom_host_on_window({ id in
            if let next = Desktop.windows[id] { Desktop.window = next }
        }, { id in
            guard let closed = Desktop.windows[id] else { return }
            closed.ended()
            if id != 0 { Desktop.windows[id] = nil }
            LeftTimers.stop()
        })
    }
}

#if LOOM_PORTABLE
import CLoomHost
import Foundation
import LoomCore
import LoomNavigation
import LoomUI

extension Desktop {
    #if os(Linux)
    static func runMainQueue() {
        for _ in 0..<16 where loom_host_main_queue_waits() || RunLoopAlarm.isDue { _ = RunLoop.main.run(mode: .default, before: .distantPast) }
    }
    #endif

    #if os(macOS)
    private static let requests = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, _ in
        if loom_host_asks() { loom_host_signal() }
    }
    #endif

    static func followMainQueue() {
        #if os(macOS)
        CFRunLoopAddObserver(CFRunLoopGetMain(), requests, .commonModes)
        #elseif os(Linux)
        guard loom_host_watch_main_queue() else { return }
        loom_host_attend { RunLoopAlarm.attend(Desktop.runMainQueue) }
        #else
        if loom_host_watch_main_queue({ RunLoopAlarm.ring() }) { RunLoopAlarm.ring() }
        #endif
        pause = { seconds in
            let end = Date().addingTimeInterval(seconds)
            while Date() < end { _ = RunLoop.main.run(mode: .default, before: min(end, Date().addingTimeInterval(0.02))) }
        }
    }
}

extension DesktopStage {
    func show() {
        Desktop.stage = self
        Desktop.begin(with: Desktop.Layer(document: screen, card: nil))
        Desktop.back = { [weak self] in self?.takesKey("escape", modifiers: 0) ?? false }
    }
}

public final class LoomHostProgram {
    public static let arguments: Set<String> = ["--size", "--min-size", "--place", "--scale", "--verbose", "--glass", "--shot", "--element", "--tree", "--click", "--tap", "--menu", "--hover", "--scroll", "--type", "--key",
                                                "--key-down", "--key-up", "--preedit", "--commit", "--drag", "--drop", "--select", "--swipe", "--pinch", "--wait", "--mouse-down", "--mouse-drag", "--mouse-up"]
    public let size: CGSize
    private let options: Options

    public init(_ arguments: [String], size: CGSize) throws {
        if let unknown = arguments.first(where: { $0.hasPrefix("--") && !Self.arguments.contains($0) }) { throw Failure("unknown option \(unknown)") }
        options = try Options(arguments, opensScreen: false)
        #if os(Linux) || os(Windows)
        ZoneData.install()
        #endif
        self.size = options.size ?? size
        #if os(Windows)
        SystemTimeZone.use()
        #endif
        Log.verbose = options.verbose
        GlassSetting.requested = options.glass
        Desktop.installPlatform(followsSystem: options.followsSystem)
        if options.shot == nil {
            HostAudio.install()
            Desktop.installSpeller(inBackground: true)
        }
        Desktop.followMainQueue()
        DesktopStage.install()
    }

    public func run(_ window: LoomViewWindow, title: String, buttons: CGPoint? = nil) throws -> Bool {
        window.root.frame.size = size
        let stage = try DesktopStage(window, title: title)
        stage.show()
        if let buttons { Desktop.main.coverTitleBar(buttons: buttons) }
        return try Desktop.run(stage.screen, options)
    }
}

/// Pictures of a LoomView drawn by the software painter, for a program that has no window: no display, no file and no GPU is touched.
/// The program makes one of these, adds its LoomViews to `window.root`, asks for `picture(scale:)` whenever it wants to show a frame, and
/// passes the input it received to `pointer`, `wheel`, `key` and `type`. A process has one at a time.
public final class LoomHostPictures {
    public enum Pointer: UInt32 {
        case move = 0, down, up, leave = 3
    }

    public struct Modifiers: OptionSet {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let shift = Modifiers(rawValue: 1), control = Modifiers(rawValue: 2), option = Modifiers(rawValue: 4), command = Modifiers(rawValue: 8)
    }

    public let window: LoomViewWindow
    private let stage: DesktopStage
    private let borrowsFonts: Bool
    private var scale: CGFloat = 1

    /// Installs the software surface for every LoomView made after this, so make the views after it.
    public init(size: CGSize, title: String) throws {
        borrowsFonts = loom_ink_begin()
        DesktopStage.install()
        window = LoomViewWindow(size: size)
        stage = try DesktopStage(window, title: title)
        stage.show()
        Desktop.drawsFrames = true
    }

    deinit {
        (Desktop.layers, Desktop.screen, Desktop.back, Desktop.stage) = ([], nil, nil, nil)
        LoomView.makeSurface = nil
        LoomHostMotion.onNeedsFrame = nil
        if borrowsFonts { loom_ink_end() }
    }

    /// The window's content changes size here; the next picture has this size.
    public func resize(to size: CGSize) { window.root.frame.size = size }

    /// Runs the document one frame and returns the picture of the first LoomView in the window, `size * scale` pixels, premultiplied BGRA.
    public func picture(scale: CGFloat) -> LoomPixelImage? {
        self.scale = scale
        let size = window.root.frame.size
        frame(Float(size.width), Float(size.height), Float(scale), LoomHostClock.now)
        return window.root.subviews.lazy.compactMap { $0 as? LoomView }.first?.snapshotImage(scale: scale)
    }

    public func pointer(_ kind: Pointer, at point: CGPoint, button: Int = 0, clicks: Int = 1, modifiers: Modifiers = []) {
        mouse(kind.rawValue, Float(point.x), Float(point.y), UInt32(max(0, min(2, button))), UInt32(max(1, min(3, clicks))), modifiers.rawValue)
    }

    public func wheel(at point: CGPoint, dx: Double, dy: Double, precise: Bool = false) {
        scroll(Float(point.x), Float(point.y), Float(dx), Float(dy), precise)
    }

    /// A key by its name ("enter", "escape", "left", "a", ...); false for a name the host does not know.
    @discardableResult
    public func key(_ name: String, modifiers: Modifiers = []) -> Bool {
        guard let index = Screen.keys.firstIndex(of: name) else { return false }
        LoomDesktop.key(0, UInt32(index), modifiers.rawValue)
        return true
    }

    public func type(_ text: String) { Desktop.screen?.paste(text) }

    public func keyUp(_ name: String) { LoomDesktop.keyUp(name) }
}
#endif

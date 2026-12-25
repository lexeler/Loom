#if LOOM_PORTABLE
import CLoomHost
import Foundation
import LoomNavigation
import LoomUI
#if LOOM_PLATFORM_SERVICES && os(Linux)
import LinuxPortal
import PlatformServices
#endif

extension Desktop {
    #if os(Linux)
    static func runMainQueue() {
        for _ in 0..<16 where loom_host_main_queue_waits() || RunLoopAlarm.isDue { _ = RunLoop.main.run(mode: .default, before: .distantPast) }
    }
    #endif

    #if os(macOS)
    private static let requests = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) { _, _ in
        PresentedWindows.shared.settle()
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
    #if LOOM_PLATFORM_SERVICES && os(Linux)
    public static var filmEncoders: PlatformMovieEncoders? {
        get { LinuxPlatform.filmEncoders }
        set { LinuxPlatform.filmEncoders = newValue }
    }
    #endif
    public let size: CGSize
    public var staysInTray = false {
        didSet { loom_host_stay_in_tray(staysInTray) }
    }
    private let options: Options

    /// `identity` is who the program is on Windows (see `HostIdentity`); without one it is LoomDesktop.
    public init(_ arguments: [String], size: CGSize, identity: HostIdentity? = nil) throws {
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
        Desktop.installPlatform(followsSystem: options.followsSystem, identity: identity)
        if options.shot == nil {
            HostAudio.install()
            Desktop.installSpeller(Speller.make())
        }
        Desktop.followMainQueue()
        DesktopStage.install()
    }

    public func run(_ window: LoomViewWindow, title: String, buttons: CGPoint? = nil) throws -> Bool {
        window.root.frame.size = size
        let stage = try DesktopStage(window, title: title)
        stage.show()
        if let buttons { Desktop.main.coverTitleBar(buttons: buttons) }
        PresentedWindows.shared.start(with: stage)
        defer { PresentedWindows.shared.end() }
        return try Desktop.run(stage.screen, options)
    }
}
#endif

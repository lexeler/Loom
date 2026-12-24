import CLoomHost
import Foundation
import LoomCore
#if LOOM_PLATFORM_SERVICES && (os(Linux) || os(Windows))
import PlatformServices
#if os(Linux)
import LinuxPortal
#else
import WindowsClipboard
#endif
#endif

extension Desktop {
    #if LOOM_PLATFORM_SERVICES && (os(Linux) || os(Windows))
    static var displays: PlatformObservation?
    static var network: PlatformObservation?
    static var settings: [PlatformObservation] = []
    private static var appearance: PlatformObservation?

    static func followSystem() {
        let application = Platform.current.application
        SystemTheme.isDark = application.effectiveAppearance == .dark
        appearance = application.observeAppearance {
            SystemTheme.isDark = application.effectiveAppearance == .dark
            for window in windows.values {
                window.perform { window.shown.forEach { $0.followSystemTheme() } }
            }
        }
        LoomStandardLibrary.reduceMotionSource = (
            current: { Platform.current.accessibility.reduceMotion },
            observe: { Platform.current.accessibility.observeDisplayOptions($0).cancel })
        SystemDisplay.follow(reduceTransparency: { Platform.current.accessibility.reduceTransparency },
                             observe: { Platform.current.accessibility.observeDisplayOptions($0).cancel })
    }
    #endif

    static func start(_ options: Options) throws -> Screen {
        guard let screenURL = options.screen else { throw Failure(Options.usage) }
        let base = screenURL.deletingLastPathComponent().deletingLastPathComponent()
        let screens = try DemoScreens.list(base)
        let made = try Screen(options, state: ["screens": DemoScreens.value(screens)])
        let cache = options.watch ? nil : Screen.Cache()
        func serve(_ home: Screen) {
            home.served = serve
            home.emitted = { [weak home] name, args in
                guard let home, name == "open", let index = args.first?.asInt, screens.indices.contains(index) else { return false }
                do {
                    var next = try Options([screens[index].file.path])
                    next.watch = options.watch
                    try show(Screen(next, cache: cache), from: home, asPage: false)
                } catch {
                    Log.warn("\(error)")
                    home.show(["problem": .string("\(error)")])
                }
                return true
            }
        }
        serve(made)
        begin(with: Layer(document: made, card: nil))
        return made
    }
}

do {
    let options = try Options(Array(CommandLine.arguments.dropFirst()))
    Log.verbose = options.verbose
    #if os(Linux) || os(Windows)
    if let text = options.spell {
        do {
            let found = try Speller.check(text)
            found.forEach { print($0) }
            exit(found.isEmpty ? 0 : 1)
        } catch {
            Log.warn("\(error)")
            exit(2)
        }
    }
    #endif
    #if LOOM_CAPTURE && (os(Linux) || os(Windows))
    if let path = options.tests {
        let report = try DesktopDocumentTests.run(path, options: options)
        print(report.summary)
        exit(report.failed == 0 ? 0 : 1)
    }
    if options.inspect, let screen = options.screen {
        let elements = try DesktopDocumentTests.inspect(screen, options: options)
        if options.question != nil {
            print(try DesktopDocumentTests.jsonString(elements))
        } else {
            print(LoomElementInspector.describeTree(elements))
        }
        exit(0)
    }
    if let predicate = options.query, let screen = options.screen {
        let payload = try DesktopDocumentTests.query(screen, predicate: predicate, options: options)
        print(try DesktopDocumentTests.jsonString(payload))
        exit(0)
    }
    if options.validate, let screen = options.screen {
        let findings = try DesktopDocumentTests.validate(screen, options: options)
        print(try DesktopDocumentTests.jsonString(findings))
        exit(0)
    }
    if let output = options.journal, let screen = options.screen {
        let journal = try DesktopDocumentTests.journal(screen, writing: output, options: options)
        let errors = journal.entries.filter { $0.kind == "error" }.map { $0.value?.asString ?? $0.name }
        print((["Recorded \(journal.entries.count) entries in \(output.path)"] + errors.prefix(8)).joined(separator: "\n"))
        exit(0)
    }
    if options.profile, let screen = options.screen {
        let report = try DesktopDocumentTests.profile(screen, options: options)
        print(report.summary(top: options.top ?? 15, unavailableReason: "hardware instruction counters are only available on macOS", countUnit: "elements"))
        exit(0)
    }
    if options.budget, let screen = options.screen {
        let report = try DesktopDocumentTests.budget(screen, options: options)
        print(try DesktopDocumentTests.jsonString(report))
        exit(report["passed"] as? Bool == true ? 0 : 1)
    }
    if let contracts = options.contractTest {
        let report = try DesktopDocumentTests.contractTest(contracts, options: options)
        print(try DesktopDocumentTests.jsonString(report))
        exit(report["passed"] as? Bool == true ? 0 : 1)
    }
    if options.record, let screen = options.screen {
        let report = try DesktopDocumentTests.record(screen, options: options)
        print(try DesktopDocumentTests.jsonString(report))
        exit(0)
    }
    if let variants = options.previews {
        let report = try DesktopDocumentTests.previews(options.screen, variantsText: variants, options: options)
        print(try DesktopDocumentTests.jsonString(report))
        exit(0)
    }
    #endif
    #if os(macOS)
    ReducedMotion.install()
    if options.followsSystem { ReducedMotion.followTransparency() }
    #endif
    GlassSetting.requested = options.glass
    #if LOOM_PLATFORM_SERVICES && (os(Linux) || os(Windows))
    #if os(Linux)
    LinuxPlatform.install()
    Desktop.running = LinuxPlatform.run
    #else
    HostWebViews.makePane = { WebPane() }
    WindowsPlatform.install()
    Desktop.running = WindowsPlatform.run
    loom_host_attend { WindowsPlatform.drain() }
    #endif
    if options.followsSystem { Desktop.followSystem() }
    if options.verbose {
        func describe() -> String {
            Platform.current.screens.all.map { "\($0.displayID ?? 0) \(Int($0.frame.minX)),\(Int($0.frame.minY)) \(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: " | ")
        }
        Log.warn("displays: " + describe())
        Desktop.displays = Platform.current.screens.observeParameters { Log.warn("displays changed: " + describe()) }
        let input = Platform.current.input
        func listLanguages(_: Notification? = nil) {
            Log.warn("keyboard: \(input.keyboardLanguage ?? "unknown") of \(input.keyboardLanguages.joined(separator: ", "))")
        }
        listLanguages()
        _ = NotificationCenter.default.addObserver(forName: input.keyboardSelectionDidChange, object: nil, queue: nil, using: listLanguages)
        #if os(Windows)
        Desktop.network = Platform.current.network.observePath(on: .main) { Log.warn("network: connected \($0.isConnected), metered \($0.isMetered)") }
        #endif
        let application = Platform.current.application, accessibility = Platform.current.accessibility
        func report() {
            let accent = application.accentColor.map { color in
                "#" + [color.red, color.green, color.blue].map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
            }
            Log.warn("appearance: dark \(application.effectiveAppearance == .dark), accent \(accent ?? "none"), "
                + "reduced motion \(accessibility.reduceMotion), reduced transparency \(accessibility.reduceTransparency), "
                + "screen reader \(accessibility.voiceOverEnabled)")
        }
        report()
        Desktop.settings = [application.observeAppearance(report), accessibility.observeDisplayOptions(report),
                            accessibility.observeAssistiveTechnology(report)]
        Desktop.settings.append(Platform.current.power.observeBattery(on: .main) { battery in
            Log.warn("battery: " + (battery.percent.map { "\($0)%" } ?? "absent"))
        })
    }
    #endif
    #if LOOM_PLATFORM_SERVICES && (os(Linux) || os(Windows))
    Screen.beep = { Platform.current.sounds.beep() }
    #if os(Linux)
    let copy = LinuxPlatform.copyThroughPasteboard()
    #else
    let copy: ((String) -> Bool)? = WindowsPlatform.copy
    #endif
    if let copy {
        Screen.copy = copy
        loom_host_on_paste {
            guard let screen = Desktop.screen, screen.editing,
                  let text = Platform.current.pasteboard.string(forType: .string) else { return }
            screen.paste(text)
        }
    }
    #endif
    #if os(Linux) || os(Windows)
    if options.shot == nil, options.bench == nil {
        SoundFiles.advice = ", --sounds can name its file"
        options.sounds?.prepare()
        HostAudio.install()
    }
    if options.bench == nil, !options.isFixture, options.shot == nil || ProcessInfo.processInfo.environment["DICPATH"] != nil {
        Screen.speller = Speller.make(inBackground: options.shot == nil)
        Screen.speller?.onChange = { for window in Desktop.windows.values { window.perform { loom_host_redraw() } } }
    }
    #endif
    let screen: Screen
    if let name = options.bench {
        #if LOOM_CAPTURE
        guard let report = options.report else { throw Failure("--bench needs --json") }
        let bench = try Bench(name, frames: options.frames, output: report)
        Desktop.draw = bench.frame
        Desktop.tick = bench.tick
        loom_host_on_tick { Desktop.tick?() ?? 0 }
        screen = bench.screen
        #else
        throw Failure("this build cannot measure \(name)")
        #endif
    } else {
        screen = try options.home ? Desktop.start(options) : Desktop.start(with: Screen(options))
    }
    #if os(Linux) || os(Windows)
    if options.watch { Desktop.follow(screen) }
    #endif
    let finished = try Desktop.run(screen, options)
    exit(finished ? 0 : 1)
} catch is Options.HelpRequested {
    print(Options.usage)
    exit(0)
} catch {
    Log.warn("\(error)")
    exit(1)
}

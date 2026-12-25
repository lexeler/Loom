import HostInput
import PlatformLinux
import PlatformServices
import XCTest
@testable import LinuxPortal

final class LinuxPlatformTests: XCTestCase {
    func testServicesWithoutALinuxVersionComeFromTheInstalledPlatform() {
        let base = Platform.current
        let platform = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle())
        XCTAssertTrue(platform.mediaControls === base.mediaControls)
        XCTAssertTrue(platform.accessibility === base.accessibility)
        XCTAssertTrue(platform.capturePermissions === base.capturePermissions)
        XCTAssertTrue(platform.location === base.location)
        XCTAssertTrue(platform.userVerification === base.userVerification)
        XCTAssertTrue(platform.mapSnapshots === base.mapSnapshots)
        XCTAssertTrue(platform.formulaFonts === base.formulaFonts)
        XCTAssertEqual(platform.biometricsAvailable, base.biometricsAvailable)
        XCTAssertEqual(platform.distanceString(meters: 1_500), base.distanceString(meters: 1_500))
        let sound = PlatformAACEncoderConfiguration(outputSampleRate: 48_000, outputChannels: 2, bitRate: 128_000)
        XCTAssertEqual(platform.makeAACEncoder(sound) == nil, base.makeAACEncoder(sound) == nil)
        let video = PlatformH264EncoderConfiguration(width: 320, height: 240, frameRate: 30, keyFrameInterval: 30, bitRate: 500_000, timescale: 600)
        XCTAssertEqual(platform.makeH264Encoder(video) == nil, base.makeH264Encoder(video) == nil)
        let helper = IsolatedHelper(name: "helper", operations: [.echo])
        XCTAssertTrue(platform.isolatedService(helper) === base.isolatedService(helper))
    }

    func testTextIsMeasuredWithTheInstalledFonts() throws {
        let fonts = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle()).fonts
        XCTAssertTrue(fonts is LinuxFonts)
        let face = fonts.typeface(named: nil, size: 20)
        try XCTSkipIf(face.glyphCount == 0, "no known font is installed")
        XCTAssertLessThan(face.width(of: "ii"), face.width(of: "WW"))
        XCTAssertFalse(face.renders("\u{10FFFF}"))
    }

    func testTheUsageOfThisProcessComesFromTheKernel() throws {
        let usage = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle()).processUsage
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "/proc/self/stat"))
        XCTAssertGreaterThan(try XCTUnwrap(usage.memoryBytes), 1 << 20)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(usage.cpuSeconds), 0)
    }

    func testTheApplicationMakesATrayItemOnTheBus() throws {
        let base = Platform.current.application, tray = Tray()
        let application = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle(), status: tray).application
        let item = try XCTUnwrap(application.makeStatusItem())
        item.setTooltip("2 unread")
        XCTAssertEqual(tray.shown?.title, "Telegram")
        XCTAssertEqual(tray.shown?.tooltip, "2 unread")
        item.remove()
        XCTAssertNil(tray.shown)
        application.dockBadgeLabel = "2"
        defer { base.dockBadgeLabel = nil }
        XCTAssertEqual(base.dockBadgeLabel, "2")
    }

    func testDisplayStaysAwakeThroughThePortal() throws {
        let bus = DesktopPortal(), base = Platform.current.application
        let application = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle()).application
        XCTAssertEqual(application.isRunning, base.isRunning)
        XCTAssertEqual(application.makeStatusItem() == nil, base.makeStatusItem() == nil)

        let request = try XCTUnwrap(application.keepDisplayAwake(reason: "Video Playing"))
        XCTAssertEqual(bus.reasons, ["Video Playing"])
        bus.lose()
        XCTAssertEqual(bus.reasons, ["Video Playing", "Video Playing"])
        request.cancel()
        request.cancel()
        XCTAssertEqual(bus.closed, ["/request/2"])
    }

    func testACameraDenialNeverFallsThroughToTheDevice() throws {
        let bus = DesktopPortal()
        let platform = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle())
        XCTAssertTrue(platform.captureDevices is LinuxCaptureDevices)
        let session = try XCTUnwrap(platform.makeCameraSession(uniqueID: "missing"))
        var events: [PlatformCameraEvent] = []
        let denied = expectation(description: "permission denied")
        session.start { events.append($0); denied.fulfill() }
        XCTAssertTrue(events.isEmpty)
        bus.answer("/camera/1", 1)
        wait(for: [denied], timeout: 5)
        XCTAssertEqual(events, [.failed(.permissionDenied)])
        session.start { events.append($0) }
        XCTAssertEqual(events, [.failed(.permissionDenied), .failed(.permissionDenied)])
        XCTAssertEqual(bus.cameraTokens.count, 1)
    }

    func testACancelledCameraRequestDropsTheGrantAndResolvesTheDeviceOnRestart() throws {
        let bus = DesktopPortal()
        let platform = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle())
        let session = try XCTUnwrap(platform.makeCameraSession(uniqueID: "missing"))
        session.start { _ in XCTFail("stopped session") }
        session.stop()
        let removed = expectation(description: "device removed")
        session.start {
            XCTAssertEqual($0, .failed(.deviceRemoved))
            removed.fulfill()
        }
        bus.answer("/camera/1", 0)
        wait(for: [removed], timeout: 5)
        XCTAssertEqual(bus.cameraTokens.count, 1)
    }

    func testTheCameraIsAskedForThroughThePortal() {
        let bus = DesktopPortal()
        let permissions = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle()).capturePermissions
        XCTAssertEqual(permissions.status(of: .video), .undetermined)
        XCTAssertEqual(permissions.status(of: .audio), .granted)
        for (index, code) in [UInt32(1), 0].enumerated() {
            let answered = expectation(description: "answer \(code)")
            permissions.request(.video) {
                XCTAssertEqual($0, code == 0)
                answered.fulfill()
            }
            bus.answer("/camera/\(index + 1)", code)
            wait(for: [answered], timeout: 5)
            XCTAssertEqual(permissions.status(of: .video), code == 0 ? .granted : .denied)
        }
        XCTAssertEqual(Set(bus.cameraTokens).count, 2)
    }

    func testAWaylandSessionOffersTheOneSourceOfThePortalForSharingTheScreen() {
        let wayland = ["XDG_SESSION_TYPE": "wayland", "WAYLAND_DISPLAY": "wayland-0"]
        func sharing(_ types: UInt32?, _ environment: [String: String], bus: Bool = true) -> PlatformScreenSharing? {
            let cast = ScreenCast(types: types)
            return LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle(), screenCast: bus ? cast : nil, environment: environment).screenSharing
        }
        XCTAssertEqual(sharing(3, wayland)?.sources().map(\.id), ["desktop_capturer_pipewire"])
        XCTAssertEqual(sharing(1, wayland)?.sources().map(\.id), ["desktop_capturer_pipewire"])
        XCTAssertEqual(sharing(0, wayland)?.sources().map(\.id), [])
        XCTAssertEqual(sharing(nil, wayland)?.sources().map(\.id), [])
        XCTAssertNil(sharing(3, [:]), "no Wayland session")
        XCTAssertNil(sharing(3, ["XDG_SESSION_TYPE": "x11", "DISPLAY": ":0"]), "an X11 session lists its own screens")
        XCTAssertNil(sharing(3, wayland, bus: false), "without the portal there is nothing to ask")
    }

    func testWhatTheServicesUnderThePlatformShareIsPassedOn() {
        let base = Platform.current
        let listed = ListedSharing()
        Platform.install(Platform.headless(screenSharing: listed))
        defer { Platform.install(base) }
        let wayland = ["XDG_SESSION_TYPE": "wayland", "WAYLAND_DISPLAY": "wayland-0"]
        XCTAssertTrue(LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle(), screenCast: ScreenCast(types: 3), environment: wayland).screenSharing === listed, "the list under it comes first, also in a Wayland session")
        XCTAssertTrue(LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle(), environment: [:]).screenSharing === listed)
    }

    func testMemoryWarningsOfThePortalReachTheMainQueueAndWakeTheWindow() {
        let bus = DesktopPortal(), wake = HostMainQueue.wake
        defer { HostMainQueue.wake = wake }
        let woken = expectation(description: "woken")
        woken.assertForOverFulfill = false
        HostMainQueue.wake = { woken.fulfill() }
        let platform = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle())
        let warned = expectation(description: "warned")
        warned.assertForOverFulfill = false
        let observation = platform.memoryPressure.observe(on: .main) { _ in
            XCTAssertTrue(Thread.isMainThread)
            warned.fulfill()
        }
        bus.warn?(255)
        wait(for: [woken, warned], timeout: 5)
        observation.cancel()
        XCTAssertNil(bus.warn)
    }

    func testACancelledObserverMissesAWarningThatIsOnItsWay() {
        let bus = DesktopPortal(), wake = HostMainQueue.wake
        defer { HostMainQueue.wake = wake }
        let woken = DispatchSemaphore(value: 0)
        HostMainQueue.wake = { woken.signal() }
        let platform = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle())
        let observation = platform.memoryPressure.observe(on: .main) { _ in XCTFail("cancelled") }
        bus.warn?(255)
        XCTAssertEqual(woken.wait(timeout: .now() + 5), .success)
        observation.cancel()
        settle()
    }

    func testNetworkPathFollowsThePortalUntilCancelled() {
        let bus = DesktopPortal()
        let platform: PlatformServicing = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle(), address: { nil })
        var paths: [PlatformNetworkPath] = []
        let observation = platform.network.observePath(on: .main) { path in
            XCTAssertTrue(Thread.isMainThread)
            paths.append(path)
        }
        settle()
        XCTAssertEqual(paths, [PlatformNetworkPath(isConnected: true, isMetered: false)])
        bus.status = PortalNetworkStatus(isAvailable: true, isMetered: true, connectivity: PortalNetworkStatus.localOnly)
        bus.networkChanged?()
        settle()
        XCTAssertEqual(paths.last, PlatformNetworkPath(isConnected: false, isMetered: true))
        bus.status = nil
        bus.networkChanged?()
        settle()
        XCTAssertEqual(paths.last, .unknown)
        XCTAssertEqual(paths.count, 3)
        observation.cancel()
        XCTAssertNil(bus.networkChanged)
    }

    func testAnotherNetworkIsReportedWhileThePortalStaysConnected() {
        let bus = DesktopPortal(), cable = Data([10, 0, 0, 2]), radio = Data([192, 168, 1, 7])
        var address: Data? = cable
        let platform = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle(), address: { address })
        var paths: [PlatformNetworkPath] = []
        let observation = platform.network.observePath(on: .main) { paths.append($0) }
        settle()
        address = radio
        bus.networkChanged?()
        settle()
        XCTAssertEqual(paths, [cable, radio].map { PlatformNetworkPath(isConnected: true, isMetered: false, address: $0) })
        observation.cancel()
    }

    func testTheProxyOfTheSystemComesFromThePortal() {
        let bus = DesktopPortal()
        let platform: PlatformServicing = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle())
        let answers: [(PortalProxyReply, SystemProxyResolution)] = [
            (.proxies(["socks5://10.0.0.1:1081", "direct://"]), .socks5(SystemProxyEndpoint(host: "10.0.0.1", port: 1081))),
            (.proxies(["direct://"]), .direct),
            (.proxies(["http://user:pass@proxy.example:3128", "direct://"]), .unavailable),
            (.proxies(["http://proxy.example:3128", "socks://user:pass@proxy.example"]), .socks5(SystemProxyEndpoint(host: "proxy.example", port: 1080))),
            (.proxies(["direct://", "socks://proxy.example"]), .direct),
            (.failed, .unavailable),
        ]
        for (reply, expected) in answers {
            bus.proxies = reply
            XCTAssertEqual(platform.systemProxy.resolve(host: "example.org"), expected)
        }
        XCTAssertEqual(bus.lookups, Array(repeating: "https://example.org:443/", count: answers.count))
    }

    func testAMissingResolverUsesTheLocalExceptionUntilThePortalStarts() {
        let bus = DesktopPortal()
        let service = LinuxSystemProxy(bus: bus, environment: {
            ["https_proxy": "socks5://proxy.example:1080", "no_proxy": "printer.local"]
        })
        XCTAssertEqual(service.resolve(host: "printer.local"), .direct)
        XCTAssertEqual(service.resolve(host: "example.org"), .socks5(SystemProxyEndpoint(host: "proxy.example", port: 1080)))
        bus.proxies = .proxies(["direct://"])
        XCTAssertEqual(service.resolve(host: "example.org"), .direct)
        bus.proxies = .failed
        XCTAssertEqual(service.resolve(host: "printer.local"), .unavailable)
    }

    func testWithoutAPortalTheProxyIsStillTheOneOfTheSystem() {
        XCTAssertTrue(LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle()).systemProxy is LinuxSystemProxy)
    }

    func testTheAddressComesFromTheRoutesOfTheSystem() {
        XCTAssertEqual(HostAddress.current(), HostAddress.current())
        XCTAssertTrue([nil, 16].contains(HostAddress.current()?.count))
    }

    func testTheObserverRetriesWhenTheRouteChangesAfterThePortalSignal() {
        let bus = DesktopPortal(), cable = Data([10, 0, 0, 2]), radio = Data([192, 168, 1, 7])
        var reads = 0
        let platform = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle(), address: {
            guard Thread.isMainThread else { XCTFail("Unexpected retry outside the observer queue"); return nil }
            reads += 1
            return reads < 4 ? cable : radio
        })
        let changed = expectation(description: "new route")
        var addresses: [Data?] = []
        let observation = platform.network.observePath(on: .main) { path in
            addresses.append(path.address)
            if path.address == radio { changed.fulfill() }
        }
        defer { observation.cancel() }
        settle()
        bus.networkChanged?()
        wait(for: [changed], timeout: 10)
        XCTAssertEqual(addresses, [cable, radio])
    }

    func testAppearanceAndReducedMotionFollowThePortal() {
        let bus = DesktopPortal()
        bus.settings = PortalAppearanceSnapshot(colorScheme: 1, accentColor: PortalRGB(red: 0.25, green: 0.5, blue: 1), enableAnimations: false)
        let platform = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle())
        let application = platform.application, accessibility = platform.accessibility
        XCTAssertEqual(application.effectiveAppearance, .dark)
        XCTAssertEqual(application.accentColor?.red, 0.25)
        XCTAssertEqual(application.accentColor?.green, 0.5)
        XCTAssertEqual(application.accentColor?.blue, 1)
        XCTAssertTrue(accessibility.reduceMotion)

        var events: [String] = []
        let appearance = application.observeAppearance { events.append("appearance") }
        let motion = accessibility.observeDisplayOptions { events.append("motion") }
        bus.change(to: bus.settings)
        settle()
        XCTAssertEqual(events, [])

        bus.change(to: PortalAppearanceSnapshot(colorScheme: 2))
        settle()
        XCTAssertEqual(events.sorted(), ["appearance", "motion"])
        XCTAssertEqual(application.effectiveAppearance, .light)
        XCTAssertNil(application.accentColor)
        XCTAssertFalse(accessibility.reduceMotion)

        appearance.cancel()
        motion.cancel()
        bus.change(to: PortalAppearanceSnapshot(colorScheme: 1, enableAnimations: false))
        settle()
        XCTAssertEqual(events.sorted(), ["appearance", "motion"])
        XCTAssertEqual(application.effectiveAppearance, .dark)
        XCTAssertTrue(accessibility.reduceMotion)
    }

    func testTheScreenReaderIsReportedAndHearsAnnouncements() {
        for portal in [DesktopPortal(), nil] {
            var isRunning = true, changed: (() -> Void)?, spoken: [String] = []
            let assistive = HostAssistive(screenReader: { isRunning }, start: { changed = $0 }, stop: {}, announce: { spoken.append($1) })
            let accessibility = LinuxPlatform(portal: portal, notifications: nil, monitors: nil, idle: idle(), assistive: assistive).accessibility
            XCTAssertTrue(accessibility.voiceOverEnabled)
            accessibility.announce(" New message\n")
            XCTAssertEqual(spoken, ["New message"])

            var events: [String] = []
            let reader = accessibility.observeAssistiveTechnology { events.append("reader") }
            let display = accessibility.observeDisplayOptions { events.append("display") }
            isRunning = false
            let told = expectation(description: "told")
            DispatchQueue.global().async {
                changed?()
                told.fulfill()
            }
            wait(for: [told], timeout: 5)
            settle()
            XCTAssertEqual(events, ["reader"])
            XCTAssertFalse(accessibility.voiceOverEnabled)
            accessibility.announce("Nobody listens")
            XCTAssertEqual(spoken, ["New message"])
            reader.cancel()
            display.cancel()
        }
    }

    func testHighContrastReducesTransparency() {
        let bus = DesktopPortal()
        let accessibility = LinuxPlatform(portal: bus, notifications: nil, monitors: nil, idle: idle()).accessibility
        XCTAssertFalse(accessibility.reduceTransparency)
        XCTAssertFalse(accessibility.voiceOverEnabled)
        var changes = 0
        let observation = accessibility.observeDisplayOptions { changes += 1 }
        defer { observation.cancel() }
        bus.highContrast = true
        settle()
        XCTAssertTrue(accessibility.reduceTransparency)
        XCTAssertFalse(accessibility.reduceMotion)
        XCTAssertEqual(changes, 1)
        bus.highContrast = false
        settle()
        XCTAssertFalse(accessibility.reduceTransparency)
        XCTAssertEqual(changes, 2)
    }

    func testWithoutAPortalTheAppearanceComesFromTheInstalledPlatform() {
        let base = Platform.current
        let application = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle(), status: Tray()).application
        XCTAssertFalse(application === base.application)
        XCTAssertEqual(application.effectiveAppearance, base.application.effectiveAppearance)
        XCTAssertEqual(application.accentColor == nil, base.application.accentColor == nil)
    }

    func testWithoutAPortalTheInstalledPlatformKeepsTheDisplayAwake() {
        let application = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle(), status: Tray()).application
        XCTAssertEqual(application.keepDisplayAwake(reason: "Video Playing") == nil, Platform.current.application.keepDisplayAwake(reason: "Video Playing") == nil)
    }

    func testIdleTimeComesFromTheReadings() {
        let platform = LinuxPlatform(portal: nil, notifications: nil, monitors: nil, idle: idle(mutter: 90_000))
        XCTAssertEqual(platform.input.idleTime, 90)
        XCTAssertEqual(platform.input.interactionIdleTime, 90)
    }

    func testEitherVariableMarksAWaylandSession() {
        XCTAssertTrue(LinuxPlatform.isWaylandSession(["XDG_SESSION_TYPE": "wayland"]))
        XCTAssertTrue(LinuxPlatform.isWaylandSession(["WAYLAND_DISPLAY": "wayland-0"]))
        XCTAssertFalse(LinuxPlatform.isWaylandSession(["XDG_SESSION_TYPE": "x11", "WAYLAND_DISPLAY": "", "DISPLAY": ":0"]))
        XCTAssertFalse(LinuxPlatform.isWaylandSession([:]))
    }

    func testTheWorkspaceReportsTheEventsOfTheSession() {
        let session = Session()
        let workspace = LinuxPlatform(portal: DesktopPortal(), notifications: nil, monitors: nil, idle: idle(), session: session).workspace
        var events: [PlatformWorkspaceEvent] = []
        let observations = PlatformWorkspaceEvent.allCases.map { event in workspace.observe(event) { events.append(event) } }
        session.send?(.locked(true)) {}
        settle()
        XCTAssertEqual(events, [.screenDidLock, .sessionDidResignActive])
        observations.forEach { $0.cancel() }
    }

    private final class Session: DesktopSessionBus {
        var send: ((DesktopSessionSignal, @escaping () -> Void) -> Void)?

        func observe(_ handler: @escaping (DesktopSessionSignal, @escaping () -> Void) -> Void) -> PlatformObservation {
            send = handler
            return PlatformBlockObservation {}
        }
    }

    private final class Tray: StatusNotifierBus {
        var shown: StatusNotifierItemDescriptor?

        func register(_ item: StatusNotifierItemDescriptor, reply: @escaping (Bool) -> Void) {
            shown = item
            reply(true)
        }
        func update(_ item: StatusNotifierItemDescriptor) { shown = item }
        func remove() { shown = nil }
        func observe(_ handler: @escaping (StatusNotifierEvent) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
    }

    private final class ListedSharing: PlatformScreenSharing {
        func sources() -> [PlatformShareSource] { [] }
        func observeSources(_ handler: @escaping ([PlatformShareSource]) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func preview(of id: String, _ settings: PlatformSharePreviewSettings) -> PlatformSharePreview? { nil }
    }

    private final class ScreenCast: PortalScreenCastBus {
        let types: UInt32?
        init(types: UInt32?) { self.types = types }
        func availableSourceTypes(reply: @escaping (UInt32?) -> Void) { reply(types) }
    }

    private final class DesktopPortal: PortalBus, PortalWorkspaceBus, PortalLocationBus, PortalInhibitBus, PortalCameraBus, PortalAppearanceBus, PortalMemoryBus, PortalNetworkBus, PortalProxyBus, PortalContrastBus, @unchecked Sendable {
        var highContrast = false { didSet { contrastChanged?() } }
        private var contrastChanged: (() -> Void)?
        func observeContrast(_ handler: @escaping () -> Void) -> PlatformObservation {
            contrastChanged = handler
            return PlatformBlockObservation { [weak self] in self?.contrastChanged = nil }
        }

        var status: PortalNetworkStatus? = PortalNetworkStatus(isAvailable: true, isMetered: false, connectivity: 4)
        var networkChanged: (() -> Void)?

        func readNetworkStatus(_ reply: @escaping (PortalNetworkStatus?) -> Void) { reply(status) }
        func onNetworkChange(_ handler: @escaping () -> Void) -> PlatformObservation {
            networkChanged = handler
            return PlatformBlockObservation { [weak self] in self?.networkChanged = nil }
        }

        var proxies = PortalProxyReply.missing
        var lookups: [String] = []
        func lookUpProxies(for uri: String, _ reply: @escaping @Sendable (PortalProxyReply) -> Void) {
            lookups.append(uri)
            reply(proxies)
        }

        var warn: ((UInt8) -> Void)?
        var settings: PortalAppearanceSnapshot?
        private var observers: [Int: (PortalAppearanceSignal) -> Void] = [:]
        var reasons: [String] = []
        var closed: [String] = []
        var cameraTokens: [String] = []
        private var answers: [String: (UInt32) -> Void] = [:]
        var uniqueName: String { ":1.1" }
        private var losses: [() -> Void] = []

        func read(_ reply: @escaping (PortalAppearanceSnapshot?) -> Void) { reply(settings) }
        func observe(_ handler: @escaping (PortalAppearanceSignal) -> Void) -> PlatformObservation {
            let id = observers.count
            observers[id] = handler
            return PlatformBlockObservation { [weak self] in self?.observers[id] = nil }
        }
        func change(to settings: PortalAppearanceSnapshot?) {
            self.settings = settings
            observers.values.forEach { $0(.changed) }
        }
        func onLowMemoryWarning(_ handler: @escaping (UInt8) -> Void) -> PlatformObservation {
            warn = handler
            return PlatformBlockObservation { [weak self] in self?.warn = nil }
        }
        func lose() { losses.forEach { $0() } }
        func inhibitIdle(token: String, reason: String, reply: @escaping (String?) -> Void) {
            reasons.append(reason)
            reply("/request/\(reasons.count)")
        }
        func accessCamera(token: String, reply: @escaping (String?) -> Void) {
            cameraTokens.append(token)
            reply("/camera/\(cameraTokens.count)")
        }
        func answer(_ handle: String, _ code: UInt32) { answers[handle]?(code) }
        func close(handle: String) { closed.append(handle) }
        func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation {
            losses.append(handler)
            return PlatformBlockObservation {}
        }
        func onResponse(handle: String, _ handler: @escaping (PortalFileChooserResponse) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func onResponse(handle: String, _ handler: @escaping (UInt32) -> Void) -> PlatformObservation {
            answers[handle] = handler
            return PlatformBlockObservation { [weak self] in self?.answers[handle] = nil }
        }
        func onLocation(session: String, _ handler: @escaping (PortalLocationUpdate) -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func onSessionClosed(session: String, _ handler: @escaping () -> Void) -> PlatformObservation { PlatformBlockObservation {} }
        func createSession(token: String, accuracy: UInt32, reply: @escaping (String?) -> Void) { reply(nil) }
        func start(session: String, token: String, reply: @escaping (String?) -> Void) { reply(nil) }
        func close(session: String) {}
        func send(_ request: PortalFileChooserRequest, reply: @escaping (String?) -> Void) { reply(nil) }
        func openURI(_ uri: String) -> Bool { false }
        func openFile(_ path: String) -> Bool { false }
        func openDirectory(containing path: String) {}
        func showItems(_ uris: [String]) -> Bool { false }
    }

    private func settle() {
        let settled = expectation(description: "settled")
        DispatchQueue.main.async { settled.fulfill() }
        wait(for: [settled], timeout: 5)
    }

    private func idle(mutter: UInt64? = nil) -> LinuxIdleTime {
        LinuxIdleTime(isWaylandSession: false, mutter: { mutter }, screenSaver: { nil })
    }
}

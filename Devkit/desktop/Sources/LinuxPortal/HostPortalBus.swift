import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices

public final class HostPortalBus: PortalBus, PortalWorkspaceBus, PortalLocationBus, PortalInhibitBus, PortalCameraBus, PortalAppearanceBus, PortalGlobalShortcutsBus, PortalMemoryBus, PortalNetworkBus, PortalProxyBus, PortalContrastBus, PortalScreenCastBus, @unchecked Sendable {
    private typealias Listeners<Value> = [UInt32: (handle: String, handler: (Value) -> Void)]

    private static let lock = NSLock()
    private static var connected: HostPortalBus?

    private let lock = NSLock()
    private let sending = NSLock()
    private var name = ""
    private var lastID: UInt32 = 0
    private var replies: [UInt32: (String?) -> Void] = [:]
    private var responses: Listeners<PortalFileChooserResponse> = [:]
    private var answers: Listeners<UInt32> = [:]
    private var places: Listeners<PortalLocationUpdate> = [:]
    private var closures: Listeners<Void> = [:]
    private var losses: [UInt32: () -> Void] = [:]
    private var readers: [UInt32: (PortalAppearanceSnapshot?) -> Void] = [:]
    private var observers: [UInt32: (PortalAppearanceSignal) -> Void] = [:]
    private var contrastObservers: [UInt32: () -> Void] = [:]
    private var hasHighContrast = false
    private var networkReaders: [UInt32: (PortalNetworkStatus?) -> Void] = [:]
    private var networkObservers: [UInt32: () -> Void] = [:]
    private var lookups: [UInt32: (proxies: [String], reply: @Sendable (PortalProxyReply) -> Void)] = [:]
    private var screenCastReaders: [UInt32: (UInt32?) -> Void] = [:]
    private var bindings: Listeners<PortalShortcutResponse> = [:]
    private var signals: [UInt32: (PortalShortcutSignal) -> Void] = [:]
    private var warnings: [UInt32: (UInt8) -> Void] = [:]
    private var uris: [String] = []
    private var shortcuts: [PortalBoundShortcut] = []
    private var answer: (session: String?, shortcuts: [PortalBoundShortcut]?)
    private var isConnected = false

    init() {}

    public static func connect() -> HostPortalBus? {
        lock.withLock {
            if let connected { return connected.lock.withLock({ connected.isConnected }) ? connected : nil }
            let bus = HostPortalBus()
            connected = bus
            guard loom_portal_connect({ kind, id, code, text in
                HostPortalBus.connected?.receive(kind, id: id, code: code, text: String(cString: text))
            }, { session, place in
                HostPortalBus.connected?.notify(\.places, String(cString: session), PortalLocationUpdate(place))
            }) else {
                connected = nil
                return nil
            }
            return bus
        }
    }

    public var uniqueName: String { lock.withLock { name } }
    public var observationCount: Int { lock.withLock { responses.count + answers.count + places.count + closures.count + losses.count + bindings.count + signals.count } }

    public func onResponse(handle: String, _ handler: @escaping (PortalFileChooserResponse) -> Void) -> PlatformObservation {
        listen(\.responses, handle, handler)
    }

    public func onResponse(handle: String, _ handler: @escaping (UInt32) -> Void) -> PlatformObservation {
        listen(\.answers, handle, handler)
    }

    public func onLocation(session: String, _ handler: @escaping (PortalLocationUpdate) -> Void) -> PlatformObservation {
        listen(\.places, session, handler)
    }

    public func onSessionClosed(session: String, _ handler: @escaping () -> Void) -> PlatformObservation {
        listen(\.closures, session, handler)
    }

    public func onResponse(handle: String, _ handler: @escaping (PortalShortcutResponse) -> Void) -> PlatformObservation {
        listen(\.bindings, handle, handler)
    }

    public func onSignal(_ handler: @escaping (PortalShortcutSignal) -> Void) -> PlatformObservation {
        let (id, isConnected) = lock.withLock {
            let id = nextID()
            if self.isConnected { signals[id] = handler }
            return (id, self.isConnected)
        }
        if !isConnected { handler(.serviceLost) }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.signals[id] = nil } }
    }

    public func onLowMemoryWarning(_ handler: @escaping (UInt8) -> Void) -> PlatformObservation {
        let id = lock.withLock {
            let id = nextID()
            warnings[id] = handler
            return id
        }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.warnings[id] = nil } }
    }

    public func onServiceLoss(_ handler: @escaping () -> Void) -> PlatformObservation {
        let (id, isConnected) = lock.withLock {
            let id = nextID()
            if self.isConnected { losses[id] = handler }
            return (id, self.isConnected)
        }
        if !isConnected { handler() }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.losses[id] = nil } }
    }

    public func send(_ request: PortalFileChooserRequest, reply: @escaping (String?) -> Void) {
        guard let id = expect(reply) else { return reply(nil) }
        sending.withLock {
            for (name, option) in request.options {
                switch option {
                case let .string(text): loom_portal_text(name, text)
                case let .flag(on): loom_portal_flag(name, on)
                case let .path(bytes): loom_portal_path(name, String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self))
                case let .filters(filters): filters.forEach(add)
                }
            }
            loom_portal_send(id, request.method.rawValue, request.parent, request.title)
        }
    }

    public func createSession(token: String, accuracy: UInt32, reply: @escaping (String?) -> Void) {
        guard let id = expect(reply) else { return reply(nil) }
        loom_portal_create_session(id, token, accuracy)
    }

    public func start(session: String, token: String, reply: @escaping (String?) -> Void) {
        guard let id = expect(reply) else { return reply(nil) }
        loom_portal_start_session(id, session, token)
    }

    public func inhibitIdle(token: String, reason: String, reply: @escaping (String?) -> Void) {
        guard let id = expect(reply) else { return reply(nil) }
        loom_portal_inhibit(id, token, reason)
    }

    public func accessCamera(token: String, reply: @escaping (String?) -> Void) {
        guard let id = expect(reply) else { return reply(nil) }
        loom_portal_access_camera(id, token)
    }

    public func makeGlobalShortcuts(sessionEvents: DesktopSessionEvents) -> PortalGlobalShortcuts {
        PortalGlobalShortcuts(bus: self, sessionEvents: sessionEvents, deliver: HostMainQueue.async)
    }

    public func createSession(token: String, sessionToken: String, reply: @escaping (String?) -> Void) {
        guard let id = expect(reply) else { return reply(nil) }
        loom_portal_create_shortcuts(id, token, sessionToken)
    }

    public func bind(session: String, shortcut: PortalShortcut, parent: String, token: String, reply: @escaping (String?) -> Void) {
        guard let id = expect(reply) else { return reply(nil) }
        loom_portal_bind_shortcut(id, session, shortcut.id, shortcut.description, shortcut.preferredTrigger ?? "", parent, token)
    }

    public func readNetworkStatus(_ reply: @escaping (PortalNetworkStatus?) -> Void) {
        let id = lock.withLock {
            let id = nextID()
            networkReaders[id] = reply
            return id
        }
        loom_portal_network(id) { id, known, available, metered, connectivity in
            guard let bus = HostPortalBus.connected else { return }
            let reply = bus.lock.withLock { bus.networkReaders.removeValue(forKey: id) }
            reply?(known ? PortalNetworkStatus(isAvailable: available, isMetered: metered, connectivity: connectivity) : nil)
            HostMainQueue.wake()
        }
    }

    public func availableSourceTypes(reply: @escaping (UInt32?) -> Void) {
        let id = lock.withLock {
            let id = nextID()
            screenCastReaders[id] = reply
            return id
        }
        loom_portal_screencast(id) { id, known, types in
            guard let bus = HostPortalBus.connected else { return }
            let reply = bus.lock.withLock { bus.screenCastReaders.removeValue(forKey: id) }
            reply?(known ? types : nil)
            HostMainQueue.wake()
        }
    }

    public func onNetworkChange(_ handler: @escaping () -> Void) -> PlatformObservation {
        guard loom_portal_network_observe({
            guard let bus = HostPortalBus.connected else { return }
            bus.lock.withLock { Array(bus.networkObservers.values) }.forEach { $0() }
        }) else { return PlatformBlockObservation {} }
        let id = lock.withLock {
            let id = nextID()
            networkObservers[id] = handler
            return id
        }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.networkObservers[id] = nil } }
    }

    public func lookUpProxies(for uri: String, _ reply: @escaping @Sendable (PortalProxyReply) -> Void) {
        guard let id = expectProxies(reply) else { return reply(.failed) }
        loom_portal_proxies(id, uri)
    }

    func expectProxies(_ reply: @escaping @Sendable (PortalProxyReply) -> Void) -> UInt32? {
        lock.withLock {
            guard isConnected else { return nil }
            let id = nextID()
            lookups[id] = ([], reply)
            return id
        }
    }

    public func read(_ reply: @escaping (PortalAppearanceSnapshot?) -> Void) {
        let id: UInt32? = lock.withLock {
            guard isConnected else { return nil }
            let id = nextID()
            readers[id] = reply
            return id
        }
        guard let id else { return reply(nil) }
        loom_portal_appearance(id) { id, found, appearance in
            HostPortalBus.connected?.follow(contrast: found && appearance.high_contrast)
            HostPortalBus.connected?.finish(id, found ? PortalAppearanceSnapshot(appearance) : nil)
        }
    }

    public func observe(_ handler: @escaping (PortalAppearanceSignal) -> Void) -> PlatformObservation {
        let id = lock.withLock {
            let id = nextID()
            observers[id] = handler
            return id
        }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.observers[id] = nil } }
    }

    public func close(handle: String) { loom_portal_close(handle) }
    public func close(request: String) { loom_portal_close(request) }
    public func close(session: String) { loom_portal_close_session(session) }

    public func openURI(_ uri: String) -> Bool { loom_portal_open_uri(uri) }
    public func openFile(_ path: String) -> Bool { loom_portal_open_file(path, false) }
    public func openDirectory(containing path: String) { _ = loom_portal_open_file(path, true) }
    public func showItems(_ uris: [String]) -> Bool { loom_portal_show_items(uris.joined(separator: "\n")) }

    private func add(_ filter: PortalFileFilter) {
        loom_portal_filter(filter.name)
        for rule in filter.rules {
            switch rule {
            case let .glob(pattern): loom_portal_rule(0, pattern)
            case let .mimeType(type): loom_portal_rule(1, type)
            }
        }
    }

    private func nextID() -> UInt32 {
        lastID &+= 1
        return lastID
    }

    private func expect(_ reply: @escaping (String?) -> Void) -> UInt32? {
        lock.withLock {
            guard isConnected else { return nil }
            let id = nextID()
            replies[id] = reply
            return id
        }
    }

    private func listen<Value>(_ listeners: ReferenceWritableKeyPath<HostPortalBus, Listeners<Value>>, _ handle: String, _ handler: @escaping (Value) -> Void) -> PlatformObservation {
        let id = lock.withLock {
            let id = nextID()
            self[keyPath: listeners][id] = (handle, handler)
            return id
        }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?[keyPath: listeners][id] = nil } }
    }

    private func notify<Value>(_ listeners: KeyPath<HostPortalBus, Listeners<Value>>, _ handle: String, _ value: Value) {
        lock.withLock { self[keyPath: listeners].values.filter { $0.handle == handle }.map(\.handler) }.forEach { $0(value) }
    }

    private func signal(_ signal: PortalShortcutSignal) {
        lock.withLock { Array(signals.values) }.forEach { $0(signal) }
    }

    private func takeShortcuts() -> [PortalBoundShortcut] {
        lock.withLock {
            defer { shortcuts = [] }
            return shortcuts
        }
    }

    var highContrast: Bool { lock.withLock { hasHighContrast } }

    func observeContrast(_ handler: @escaping () -> Void) -> PlatformObservation {
        let id = lock.withLock {
            let id = nextID()
            contrastObservers[id] = handler
            return id
        }
        return PlatformBlockObservation { [weak self] in self?.lock.withLock { self?.contrastObservers[id] = nil } }
    }

    private func follow(contrast: Bool) {
        let handlers = lock.withLock {
            defer { hasHighContrast = contrast }
            return contrast == hasHighContrast ? [] : Array(contrastObservers.values)
        }
        handlers.forEach { $0() }
    }

    private func finish(_ id: UInt32, _ snapshot: PortalAppearanceSnapshot?) {
        lock.withLock { readers.removeValue(forKey: id) }?(snapshot)
    }

    func receive(_ kind: UInt32, id: UInt32, code: UInt32, text: String) {
        switch kind {
        case 0:
            lock.withLock {
                name = text
                isConnected = true
            }
        case 1:
            lock.withLock { replies.removeValue(forKey: id) }?(code == 1 ? text : nil)
        case 2:
            lock.withLock { uris.append(text) }
        case 3:
            let uris = lock.withLock {
                defer { self.uris = [] }
                return self.uris
            }
            notify(\.responses, text, PortalFileChooserResponse(code: code, uris: uris))
        case 5:
            let answer = lock.withLock {
                defer { self.answer = (nil, nil) }
                return self.answer
            }
            notify(\.answers, text, code)
            notify(\.bindings, text, PortalShortcutResponse(code: code, session: answer.session, shortcuts: answer.shortcuts))
        case 6:
            notify(\.closures, text, ())
            signal(.closed(session: text))
        case 7:
            lock.withLock { Array(observers.values) }.forEach { $0(.changed) }
        case 8:
            lock.withLock { shortcuts.append(PortalBoundShortcut(id: text, triggerDescription: nil)) }
        case 9:
            lock.withLock { shortcuts.popLast().map { shortcuts.append(PortalBoundShortcut(id: $0.id, triggerDescription: text)) } }
        case 10:
            let shortcuts = takeShortcuts()
            lock.withLock { answer = (text.isEmpty ? nil : text, code == 1 ? shortcuts : nil) }
        case 11:
            guard let id = takeShortcuts().first?.id else { return }
            signal(code == 1 ? .activated(session: text, id: id) : .deactivated(session: text, id: id))
        case 12:
            signal(.changed(session: text, shortcuts: takeShortcuts()))
        case 13:
            lock.withLock { Array(warnings.values) }.forEach { $0(UInt8(clamping: code)) }
        case 14:
            lock.withLock { lookups[id]?.proxies.append(text) }
        case 15:
            guard let lookup = lock.withLock({ lookups.removeValue(forKey: id) }) else { return }
            lookup.reply(code == 0 ? .proxies(lookup.proxies) : code == 1 ? .missing : .failed)
        default:
            let (handlers, unanswered, pending) = lock.withLock {
                let pending = Array(lookups.values)
                lookups.removeAll()
                guard id == 1 else { return (Array(losses.values), [(String?) -> Void](), pending) }
                defer { replies = [:] }
                isConnected = false
                return (Array(losses.values), Array(replies.values), pending)
            }
            pending.forEach { $0.reply(.failed) }
            handlers.forEach { $0() }
            signal(.serviceLost)
            unanswered.forEach { $0(nil) }
            guard id == 1 else { return }
            let (readers, observers) = lock.withLock {
                defer { self.readers = [:] }
                return (Array(self.readers.values), Array(self.observers.values))
            }
            readers.forEach { $0(nil) }
            observers.forEach { $0(.invalidated) }
        }
    }
}

private extension PortalAppearanceSnapshot {
    init(_ appearance: LoomPortalAppearance) {
        self.init(colorScheme: Int(appearance.color_scheme),
                  accentColor: appearance.has_accent ? PortalRGB(red: appearance.red, green: appearance.green, blue: appearance.blue) : nil,
                  enableAnimations: !appearance.reduced_motion)
    }
}

private extension PortalLocationUpdate {
    init(_ place: LoomLocation) {
        self.init(latitude: place.latitude, longitude: place.longitude, altitude: place.altitude.measured, accuracy: place.accuracy,
                  speed: place.speed.measured, heading: place.heading.measured,
                  seconds: place.dated ? place.seconds : nil, microseconds: place.dated ? place.microseconds : nil)
    }
}

private extension LoomReading {
    var measured: Double? { known ? value : nil }
}

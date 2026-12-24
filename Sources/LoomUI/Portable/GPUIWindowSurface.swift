import Foundation

struct GPUIWindowGeometry: Equatable {
    let width: Int
    let height: Int
    let scale: CGFloat

    init?(size: CGSize, scale: CGFloat) {
        guard scale > 0,
              let width = Int(exactly: (size.width * scale).rounded()), width > 0,
              let height = Int(exactly: (size.height * scale).rounded()), height > 0 else { return nil }
        self.width = width
        self.height = height
        self.scale = scale
    }
}

enum GPUIWindowFrame {
    case unavailable
    case failed
    case waiting
    case refused
    case presented(changed: Bool, animates: Bool)
}

protocol GPUIWindowBackend: AnyObject {
    associatedtype Window: AnyObject
    associatedtype Target

    static func visibleTarget(for window: Window) -> Target?
    static func isOrderedOut(_ window: Window) -> Bool
    init()
    var showsFrames: Bool { get }
    func present(_ target: Target, at time: Double?, ticking: Bool, stop: () -> Void) -> GPUIWindowFrame
    func startClock(_ tick: @escaping () -> Void) -> (() -> Void)?
    func rest()
    func release()
}

final class GPUIWindowSurface<Backend: GPUIWindowBackend> {
    private static var quietFrames: Int { 20 }
    private static var restDelay: TimeInterval { 3 }
    private(set) weak var window: Backend.Window?
    private(set) var backend: Backend?
    private(set) var submissions = 0
    private var stopClock: (() -> Void)?
    private var ticked = false
    private var quiet = 0
    private var failed = false
    private var pendingRest: AnyObject?
    private let schedule: (TimeInterval, @escaping () -> Void) -> Void

    var keepsClock: Bool { stopClock != nil }
    var showsFrames: Bool { backend?.showsFrames == true }

    init(window: Backend.Window, schedule: @escaping (TimeInterval, @escaping () -> Void) -> Void = { DispatchQueue.main.asyncAfter(deadline: .now() + $0, execute: $1) }) {
        self.window = window
        self.schedule = schedule
    }

    deinit { release() }

    func release() {
        stop()
        pendingRest = nil
        quiet = 0
        let live = backend
        backend = nil
        live?.release()
    }

    private func stop() {
        stopClock?()
        stopClock = nil
        ticked = false
    }

    private func restLater() {
        let token = NSObject()
        pendingRest = token
        schedule(Self.restDelay) { [weak self] in
            guard let self, self.pendingRest === token else { return }
            self.pendingRest = nil
            guard let window = self.window, Backend.isOrderedOut(window) else { return }
            self.stop()
            self.backend?.rest()
        }
    }

    func present(at driven: Double?) {
        guard !failed, let window else { return }
        guard let target = Backend.visibleTarget(for: window) else {
            if pendingRest == nil, showsFrames, Backend.isOrderedOut(window) { restLater() }
            return
        }
        pendingRest = nil
        if driven == nil, keepsClock, !ticked { return }
        ticked = false
        let live: Backend
        if let backend {
            live = backend
        } else {
            live = Backend()
            backend = live
        }
        let frame = live.present(target, at: driven, ticking: keepsClock, stop: stop)
        guard backend === live else { return }
        switch frame {
        case .unavailable:
            return
        case .failed:
            failed = true
            release()
            return
        case .waiting, .refused:
            quiet = 0
        case let .presented(changed, animates):
            if changed { submissions += 1 }
            guard driven == nil else { return }
            quiet = changed || animates ? 0 : min(Self.quietFrames, quiet + 1)
        }
        guard driven == nil else { return }
        if quiet >= Self.quietFrames {
            stop()
        } else if !keepsClock {
            stopClock = live.startClock { [weak self] in self?.ticked = true }
        }
    }
}

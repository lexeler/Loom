#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformServices
import PlatformWindows

final class HostMediaControls: WindowsMediaHost {
    let supportsArtwork = true

    private static let lock = NSLock()
    private static var lastID = 0
    private static var handlers: [Int: (WindowsMediaEvent) -> Void] = [:]

    func apply(_ state: WindowsMediaState, changes: WindowsMediaChanges) -> Bool { apply(state, artwork: nil, changes: changes) }

    func apply(_ state: WindowsMediaState, artwork: Data?, changes: WindowsMediaChanges) -> Bool {
        let transport = LoomTransport(status: state.status.rawValue, kind: state.display.type.rawValue, rate: state.rate,
                                      position: state.timeline.position, end: state.timeline.end,
                                      minimum_seek: state.timeline.minimumSeek, maximum_seek: state.timeline.maximumSeek,
                                      next: state.isNextEnabled, previous: state.isPreviousEnabled)
        let picture = [UInt8](artwork ?? Data())
        return loom_show_transport(transport, UInt32(changes.rawValue), state.display.title, state.display.artist, picture, picture.count)
    }

    func clear() { loom_transport_clear() }

    func observe(_ handler: @escaping (WindowsMediaEvent) -> Void) -> PlatformObservation {
        let id = Self.lock.withLock { () -> Int in
            Self.lastID += 1
            Self.handlers[Self.lastID] = handler
            return Self.lastID
        }
        loom_transport_observe { kind, value in HostMediaControls.receive(kind, value) }
        return PlatformBlockObservation { Self.lock.withLock { Self.handlers[id] = nil } }
    }

    private static func receive(_ kind: UInt32, _ value: Int64) {
        let event: WindowsMediaEvent
        switch kind {
        case 0: event = .button(Int32(truncatingIfNeeded: value))
        case 1: event = .positionRequested(value)
        default: event = .controlsAvailable
        }
        WindowsPlatform.onMain {
            for handler in lock.withLock({ handlers.sorted { $0.key < $1.key }.map(\.value) }) { handler(event) }
        }
    }
}
#endif

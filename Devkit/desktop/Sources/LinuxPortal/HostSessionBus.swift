import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices

public final class HostSessionBus: LinuxSessionHost {
    public static let shared = HostSessionBus()
    private static let services: [LinuxSessionService] = [.login, .screenSaver, .display]

    private let lock = NSLock()
    private var lastID: UInt64 = 0
    private var observers: [UInt64: (LinuxSessionChange) -> Void] = [:]
    private var replies: [UInt64: (Int32, Int32) -> Void] = [:]

    private init() {}

    public func observe(_ handler: @escaping (LinuxSessionChange) -> Void) -> PlatformObservation {
        let id = nextID { observers[$0] = handler }
        loom_session_observe { kind, id, first, second in HostSessionBus.shared.receive(kind, id: id, first, second) }
        return PlatformBlockObservation { [self] in lock.withLock { observers[id] = nil } }
    }

    public func readLoginSession(_ reply: @escaping ([String: Bool]?) -> Void) {
        read(0) { active, locked in reply(["Active": active, "LockedHint": locked].compactMapValues(Self.flag)) }
    }

    public func readScreenSaver(_ reply: @escaping (Bool?) -> Void) {
        read(1) { isActive, _ in reply(Self.flag(isActive)) }
    }

    public func readPowerSaveMode(_ reply: @escaping (Int32?) -> Void) {
        read(2) { mode, _ in reply(mode) }
    }

    public func inhibitSleep(_ reply: @escaping (PlatformObservation?) -> Void) {
        ask(loom_session_delay_sleep) { id, isHeld, _ in
            reply(isHeld == 1 ? PlatformBlockObservation { loom_session_allow_sleep(id) } : nil)
        }
    }

    private static func flag(_ value: Int32) -> Bool? { value < 0 ? nil : value == 1 }

    private func read(_ service: UInt32, reply: @escaping (Int32, Int32) -> Void) {
        ask({ loom_session_read($0, service) }) { reply($1, $2) }
    }

    private func ask(_ call: (UInt64) -> Bool, reply: @escaping (UInt64, Int32, Int32) -> Void) {
        let id = nextID { id in replies[id] = { reply(id, $0, $1) } }
        if !call(id) { answer(id, -1, -1) }
    }

    private func answer(_ id: UInt64, _ first: Int32, _ second: Int32) {
        lock.withLock { replies.removeValue(forKey: id) }?(first, second)
    }

    private func nextID(_ add: (UInt64) -> Void) -> UInt64 {
        lock.withLock {
            lastID += 1
            add(lastID)
            return lastID
        }
    }

    private func receive(_ kind: UInt32, id: UInt64, _ first: Int32, _ second: Int32) {
        let change: LinuxSessionChange
        switch kind {
        case 0: change = .owner(Self.services[Int(id)], isRunning: first == 1)
        case 1: change = .properties(Self.services[Int(id)], changed: [], invalidated: ["Active", "LockedHint", "PowerSaveMode"])
        case 2: change = .prepareForSleep(first == 1)
        case 3: change = .screenSaver(first == 1)
        default: return answer(id, first, second)
        }
        lock.withLock { Array(observers.values) }.forEach { $0(change) }
    }
}

#if LOOM_PLATFORM_SERVICES
import Foundation

final class HostReplies<Value> {
    private let lock = NSLock()
    private var lastID: UInt32 = 0
    private var waiting: [UInt32: (Value) -> Void] = [:]

    func add(_ reply: @escaping (Value) -> Void) -> UInt32 {
        lock.withLock {
            repeat { lastID &+= 1 } while waiting[lastID] != nil
            waiting[lastID] = reply
            return lastID
        }
    }

    @discardableResult
    func remove(_ id: UInt32) -> ((Value) -> Void)? { lock.withLock { waiting.removeValue(forKey: id) } }

    func answer(_ id: UInt32, _ value: Value) { remove(id)?(value) }
    func send(_ id: UInt32, _ value: Value) { lock.withLock { waiting[id] }?(value) }
}
#endif

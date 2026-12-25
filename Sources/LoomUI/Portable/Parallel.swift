import Foundation

enum LoomParallel {
    private final class Slot<T> {
        var value: T?
    }

    static func mapOnWorkers<T>(_ count: Int, queue: DispatchQueue, _ body: @escaping (Int) -> T?) -> [T?] {
        guard count > 1 else { return count == 1 ? [body(0)] : [] }
        let slots = (0..<count).map { _ in Slot<T>() }
        let group = DispatchGroup()
        queue.async(group: group) {
            DispatchQueue.concurrentPerform(iterations: count - 1) { index in
                let i = index + 1
                slots[i].value = body(i)
            }
        }
        slots[0].value = body(0)
        group.wait()
        return slots.map { $0.value }
    }

    static func mapOffMain<T>(_ count: Int, queue: DispatchQueue, _ body: @escaping (Int) -> T?) -> [T?] {
        guard count > 0 else { return [] }
        if count == 1 {
            let slot = Slot<T>()
            let group = DispatchGroup()
            queue.async(group: group, qos: .userInteractive, flags: .enforceQoS) {
                slot.value = body(0)
            }
            group.wait()
            return [slot.value]
        }
        let slots = (0..<count).map { _ in Slot<T>() }
        let group = DispatchGroup()
        queue.async(group: group, qos: .userInteractive, flags: .enforceQoS) {
            if count == 1 {
                slots[0].value = body(0)
            } else {
                DispatchQueue.concurrentPerform(iterations: count) { i in slots[i].value = body(i) }
            }
        }
        group.wait()
        return slots.map { $0.value }
    }

    static func map<T>(_ count: Int, _ body: (Int) -> T?) -> [T?] {
        if count <= 0 { return [] }
        if count == 1 { return [body(0)] }
        let slots = (0..<count).map { _ in Slot<T>() }
        DispatchQueue.concurrentPerform(iterations: count) { i in slots[i].value = body(i) }
        return slots.map { $0.value }
    }
}

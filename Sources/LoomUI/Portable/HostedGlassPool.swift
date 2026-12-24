import LoomCore

protocol LoomHostedGlassMember: AnyObject {
    var poolKey: String { get }
}

final class LoomHostedGlassPool<Slot: LoomHostedGlassMember> {
    private var buckets: [String: [Slot]] = [:]

    func recycle(_ slot: Slot, backdrop: Value) {
        let key = slot.poolKey
        guard LoomHostedGlassPoolPolicy.canRecycle(reuse: LoomSurfaceValues.field(backdrop, "reuse"),
                                                  count: buckets[key]?.count ?? 0) else { return }
        buckets[key, default: []].append(slot)
    }

    private func take(_ key: String, matchesSpec: (Slot) -> Bool, matchesTint: (Slot) -> Bool) -> Slot? {
        func remove(from list: inout [Slot]?) -> Slot? {
            guard let index = list.flatMap({
                LoomHostedGlassPoolPolicy.reuseIndex(in: $0, matchesSpec: matchesSpec, matchesTint: matchesTint)
            }) else { return nil }
            let slot = list?.remove(at: index)
            if list?.isEmpty == true { list = nil }
            return slot
        }
        return remove(from: &buckets[key])
    }

    func acquire(current: Slot?, key: String, backdrop: Value, blends: (Slot) -> Bool,
                 matchesSpec: (Slot) -> Bool, matchesTint: (Slot) -> Bool,
                 retire: (Slot) -> Void, make: () -> Slot?) -> (slot: Slot, replaced: Slot?)? {
        var replaced: Slot?
        if let current {
            if current.poolKey == key { return (current, nil) }
            if blends(current) {
                replaced = current
            } else {
                retire(current)
            }
        }
        if LoomHostedGlassPoolPolicy.allowsReuse(LoomSurfaceValues.field(backdrop, "reuse")),
           let reusable = take(key, matchesSpec: matchesSpec, matchesTint: matchesTint) {
            return (reusable, replaced)
        }
        guard let created = make() else { return nil }
        return (created, replaced)
    }
}

struct P3ContactEnds {
    private struct Link {
        var next: Int32
        var previous: Int32
    }

    static let fewest = 256
    static let enough = 512

    private var heads = P3Buffer<Int32>(capacity: 0)
    private var links = P3Buffer<Link>(capacity: 0)

    var bytes: Int { heads.bytes + links.bytes }

    func free() { heads.free(); links.free() }

    mutating func fill(_ contacts: P3Buffer<P3Contact>, bodies: Int) {
        heads.resize(bodies, -1)
        links.reserve(contacts.count * 2)
        for i in 0..<contacts.count { append(contacts[i].bodyA, contacts[i].bodyB) }
    }

    mutating func empty() {
        heads.removeAll()
        links.removeAll()
    }

    mutating func addBody() { heads.append(-1) }

    mutating func append(_ a: Int32, _ b: Int32) {
        push(a)
        push(b)
    }

    mutating func swapRemove(_ contact: Int, _ a: Int32, _ b: Int32, last: (a: Int32, b: Int32)) {
        let end = Int32(contact * 2), final = Int32(links.count - 2)
        unlink(end, a)
        unlink(end + 1, b)
        if end != final {
            move(final, to: end, last.a)
            move(final + 1, to: end + 1, last.b)
        }
        links.removeLast()
        links.removeLast()
    }

    func contacts(of body: Int32, limit: Int) -> [Int32]? {
        var found: [Int32] = [], end = heads[body]
        found.reserveCapacity(min(limit, 16))
        while end >= 0 {
            guard found.count < limit else { return nil }
            found.append(end >> 1)
            end = links[end].next
        }
        found.sort()
        return found
    }

    private mutating func push(_ body: Int32) {
        let end = Int32(links.count), next = heads[body]
        links.append(Link(next: next, previous: -1))
        if next >= 0 { links[next].previous = end }
        heads[body] = end
    }

    private func unlink(_ end: Int32, _ body: Int32) {
        let link = links[end]
        if link.previous >= 0 { links[link.previous].next = link.next } else { heads[body] = link.next }
        if link.next >= 0 { links[link.next].previous = link.previous }
    }

    private func move(_ end: Int32, to place: Int32, _ body: Int32) {
        let link = links[end]
        links[place] = link
        if link.previous >= 0 { links[link.previous].next = place } else { heads[body] = place }
        if link.next >= 0 { links[link.next].previous = place }
    }
}

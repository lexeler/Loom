import LoomCore

public final class DrawingWatch {
    public private(set) var due: Set<ObjectIdentifier> = []
    private var asked: [ObjectIdentifier: Double] = [:]
    private var drawn: [ObjectIdentifier] = []
    private var time: Double?

    public init() {}

    func begin(at time: Double) {
        due = Set(asked.filter { $0.value <= time + 0.002 }.keys)
        self.time = time
        asked.removeAll(keepingCapacity: true)
    }

    func end() { time = nil }
    func enter(_ element: Element) { drawn.append(ObjectIdentifier(element)) }
    func leave() { drawn.removeLast() }

    func ask(in seconds: Double) {
        guard let time, let element = drawn.last else { return }
        asked[element] = min(asked[element] ?? .infinity, time + seconds)
    }
}

final class LoomAllocatorRelief {
    private static let covered = 0.75
    private var tickets = 0
    private var pending: Double?
    private var latest = -Double.infinity
    private let now: () -> Double
    private let schedule: (Double, @escaping () -> Void) -> Void
    private let release: () -> Void

    init(now: @escaping () -> Double, schedule: @escaping (Double, @escaping () -> Void) -> Void, release: @escaping () -> Void) {
        self.now = now
        self.schedule = schedule
        self.release = release
    }

    static func paysOff(closedLayers: Int, drawsWithGPUI: Bool) -> Bool {
        closedLayers >= 100 && !drawsWithGPUI
    }

    func request(after delay: Double) {
        let due = now() + delay
        latest = max(latest, due)
        guard pending.map({ due < $0 }) ?? true else { return }
        start(at: due, after: delay)
    }

    private func start(at due: Double, after delay: Double) {
        pending = due
        tickets += 1
        let ticket = tickets
        schedule(delay) { [weak self] in
            guard let self, ticket == self.tickets else { return }
            self.pending = nil
            self.release()
            guard self.latest > due + LoomAllocatorRelief.covered else { return }
            self.start(at: self.latest, after: self.latest - due)
        }
    }
}

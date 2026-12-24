import Foundation

public struct LoomHostTime {
    private static let precision = 1e-6

    let now: () -> Double
    let date: () -> Double
    let wait: (Double, @escaping () -> Void) -> () -> Void

    public init(now: @escaping () -> Double, date: @escaping () -> Double, wait: @escaping (Double, @escaping () -> Void) -> () -> Void) {
        self.now = now
        self.date = date
        self.wait = wait
    }

    func clock(_ interval: Double, aligned: Bool, fire: @escaping () -> Bool) -> () -> Void {
        var due = now() + interval
        var cancel: () -> Void = {}
        var stopped = false
        func arm() {
            if aligned {
                let rest = interval - date().truncatingRemainder(dividingBy: interval)
                due = now() + (rest > Self.precision ? rest : interval)
            }
            cancel = wait(max(0, due - now() - Self.precision)) {
                guard !stopped else { return }
                if !aligned { due += (max(0, (now() - due) / interval).rounded(.down) + 1) * interval }
                if fire(), !stopped { arm() }
            }
        }
        arm()
        return {
            stopped = true
            cancel()
        }
    }
}

import CLoomBridge

private struct Change {
    let layer: LoomAnimationLayer
    let property: LoomAnimationProperty
    let destination: Double
    let timing: LoomAnimationTiming?
    let keyframes: [LoomAnimationKeyframe]
    let segments: [StrokeKeyframes.Segment]?
    let completion: ((Bool) -> Void)?

    func words(token: UInt64, into input: inout [UInt64], timeline: LoomAnimationTimeline) {
        let property = [LoomAnimationProperty.positionX, .positionY, .opacity].firstIndex(of: property) ?? 0
        let frames: UInt64 = keyframes.isEmpty && segments == nil ? 0 : 2
        input += [layer.timeline === timeline ? layer.place : .max, UInt64(property), destination.bitPattern, token, (timing == nil ? 0 : 1) | frames | (segments == nil ? 0 : 4)]
        if let timing { timing.append(to: &input) }
        guard frames != 0 else { return }
        input.append(UInt64(keyframes.count))
        for frame in keyframes { input += [frame.time.bitPattern, frame.value.bitPattern] }
        guard let segments else { return }
        input.append(UInt64(segments.count))
        for segment in segments {
            switch segment {
            case .hold: input += [0, 0, 0, 0, 0]
            case .linear: input += [1, 0, 0, 0, 0]
            case let .eased(e): input += [2, e.x1.bitPattern, e.y1.bitPattern, e.x2.bitPattern, e.y2.bitPattern]
            }
        }
    }
}

private extension LoomAnimationTiming {
    func append(to input: inout [UInt64]) {
        var head: UInt64 = hasFiniteParameters ? 1 << 8 : 0
        var parameters = [0.0, 0, 0, 0]
        switch kind {
        case let .timing(name): head |= UInt64(["linear", "easeIn", "easeOut", "easeInOut"].firstIndex(of: name) ?? 4) << 16
        case let .spring(mass, stiffness, damping, springDuration): (head, parameters) = (head | 1, [mass, stiffness, damping, springDuration])
        case let .bezier(a, b, c, d): (head, parameters) = (head | 2, [a, b, c, d])
        }
        input += [head] + parameters.map(\.bitPattern) + [duration.bitPattern, delay.bitPattern]
    }
}

public final class LoomAnimationTimeline {
    public struct Transaction {
        fileprivate var changes: [Change] = []

        public mutating func set(_ layer: LoomAnimationLayer, _ property: LoomAnimationProperty, to value: Double,
                                 timing: LoomAnimationTiming? = nil, keyframes: [LoomAnimationKeyframe] = [],
                                 segments: [StrokeKeyframes.Segment]? = nil,
                                 completion: ((Bool) -> Void)? = nil) {
            changes.append(Change(layer: layer, property: property, destination: value, timing: timing,
                                  keyframes: keyframes, segments: segments, completion: completion))
        }
    }

    private let render: ([LoomAnimationUpdate]) -> Void
    private let handle = loom_clock_timeline_new()
    private var layers: [LoomAnimationLayer?] = []
    private var running = 0
    private var tokens: [UInt64: (Bool) -> Void] = [:]
    private var lastToken: UInt64 = 0
    private var reply: [UInt64] = []
    private var shown: [LoomAnimationUpdate] = []

    private enum Delivery {
        case transaction(Transaction, Double)
        case cancellation([(Bool) -> Void])
    }

    private var delivering = false
    private var pending: [Delivery] = []

    public init(render: @escaping ([LoomAnimationUpdate]) -> Void = { _ in }) {
        self.render = render
    }

    deinit { _ = loom_clock_timeline_free(handle) }

    public var hasAnimations: Bool { running > 0 }

    public func makeLayer(_ state: LoomLayerState = .init()) -> LoomAnimationLayer {
        let layer = LoomAnimationLayer(state, timeline: self)
        let made = step([0] + [layer.model.positionX, layer.model.positionY, layer.model.opacity].map(\.bitPattern), changes: 0)
        layer.place = made.id
        let index = Int(layer.place & 0xffff_ffff)
        if index == layers.count { layers.append(layer) } else { layers[index] = layer }
        return layer
    }

    public func remove(_ layer: LoomAnimationLayer) {
        guard layer.timeline === self else { return }
        layer.timeline = nil
        let gone = step([1, layer.place], changes: 0)
        layers[Int(layer.place & 0xffff_ffff)] = nil
        let cancelled = gone.completions.compactMap { tokens.removeValue(forKey: $0.token) }
        if !cancelled.isEmpty { submit(.cancellation(cancelled)) }
    }

    public func commit(at time: Double, _ changes: (inout Transaction) -> Void) {
        var transaction = Transaction()
        changes(&transaction)
        submit(.transaction(transaction, time))
    }

    public func advance(to time: Double) {
        submit(.transaction(Transaction(), time))
    }

    private func submit(_ delivery: Delivery) {
        if delivering {
            pending.append(delivery)
        } else {
            performDelivery { deliver(delivery) }
        }
    }

    private func deliver(_ delivery: Delivery) {
        switch delivery {
        case let .transaction(transaction, timestamp):
            applyNow(transaction, at: timestamp)
        case let .cancellation(callbacks):
            for callback in callbacks { callback(false) }
        }
    }

    func performDelivery(_ body: () -> Void) {
        if delivering {
            body()
            return
        }
        delivering = true
        body()
        var batch: [Delivery] = []
        while !pending.isEmpty {
            swap(&batch, &pending)
            batch.reverse()
            while let next = batch.popLast() { deliver(next) }
        }
        delivering = false
    }

    private func step(_ input: [UInt64], changes: Int) -> (id: UInt64, completions: [(token: UInt64, finished: Bool)]) {
        let capacity = 5 + 4 * running + 6 * changes
        if reply.count < capacity { reply = [UInt64](repeating: 0, count: capacity) }
        guard loom_clock_timeline_step(handle, input, input.count, &reply, capacity) == LOOM_BRIDGE_DONE else {
            preconditionFailure("the clock refused a call")
        }
        running = Int(reply[3])
        let updates = Int(reply[0]), models = Int(reply[1])
        shown.removeAll(keepingCapacity: true)
        for entry in 0 ..< updates + models {
            let at = 5 + 2 * entry
            let layer = layers[Int(reply[at] >> 8)]!
            let property: LoomAnimationProperty
            switch reply[at] & 0xff {
            case 0: property = .positionX
            case 1: property = .positionY
            default: property = .opacity
            }
            let value = Double(bitPattern: reply[at + 1])
            if entry < updates {
                layer.presentation[property] = value
                shown.append(LoomAnimationUpdate(layer: layer, property: property, value: value))
            } else {
                layer.model[property] = value
            }
        }
        var done: [(token: UInt64, finished: Bool)] = []
        for entry in 0 ..< Int(reply[2]) {
            let at = 5 + 2 * (updates + models + entry)
            done.append((token: reply[at], finished: reply[at + 1] == 1))
        }
        return (reply[4], done)
    }

    private func applyNow(_ transaction: Transaction, at timestamp: Double) {
        var input: [UInt64] = [2, timestamp.bitPattern, UInt64(transaction.changes.count)]
        for change in transaction.changes {
            var token: UInt64 = 0
            if let completion = change.completion {
                lastToken += 1
                (token, tokens[lastToken]) = (lastToken, completion)
            }
            change.words(token: token, into: &input, timeline: self)
        }
        let result = step(input, changes: transaction.changes.count)
        if !shown.isEmpty { render(shown) }
        for done in result.completions { tokens.removeValue(forKey: done.token)?(done.finished) }
    }
}

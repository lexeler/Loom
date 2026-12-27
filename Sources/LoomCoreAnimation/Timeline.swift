import CLoomBridge

private struct Change {
    let layer: LoomAnimationLayer
    let property: LoomAnimationProperty
    let destination: Double
    let timing: LoomAnimationTiming?
    let keyframes: [LoomAnimationKeyframe]
    let segments: [StrokeKeyframes.Segment]?
    let completion: ((Bool) -> Void)?

    func words(place: UInt64, token: UInt64, into input: inout [UInt64]) {
        let property = [LoomAnimationProperty.positionX, .positionY, .opacity].firstIndex(of: property) ?? 0
        let frames: UInt64 = keyframes.isEmpty && segments == nil ? 0 : 2
        input += [place, UInt64(property), destination.bitPattern, token, (timing == nil ? 0 : 1) | frames | (segments == nil ? 0 : 4)]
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
    private var handle: UInt64 = 0
    private var held: [LoomAnimationLayer?] = []
    private var running = 0
    private var tokens: [UInt64: (layer: LoomAnimationLayer?, done: ((Bool) -> Void)?)] = [:]
    private var released: [UInt64] = []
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
    package var placesMade: Int { held.count }

    public func makeLayer(_ state: LoomLayerState = .init()) -> LoomAnimationLayer {
        LoomAnimationLayer(state, timeline: self)
    }

    private func givePlace(to layer: LoomAnimationLayer) -> UInt64 {
        if let place = layer.place { return place }
        let place = step([0] + [layer.model.positionX, layer.model.positionY, layer.model.opacity].map(\.bitPattern), changes: 0).id
        layer.place = place
        if Self.index(of: place) == held.count { held.append(nil) }
        return place
    }

    private static func index(of place: UInt64) -> Int { Int(place & 0xffff_ffff) }

    public func remove(_ layer: LoomAnimationLayer) {
        guard layer.timeline === self else { return }
        layer.timeline = nil
        guard let place = layer.place else { return }
        let gone = step([1, place], changes: 0)
        (layer.running, held[Self.index(of: place)]) = (0, nil)
        let cancelled = gone.completions.compactMap { tokens.removeValue(forKey: $0.token)?.done }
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

    func forget(_ place: UInt64) {
        released.append(place)
    }

    private func letGo(_ layer: LoomAnimationLayer) {
        if layer.running == 0, let place = layer.place { held[Self.index(of: place)] = nil }
    }

    private func giveBackDroppedPlaces() {
        var scratch = [UInt64](repeating: 0, count: 5 + 4 * running)
        for place in released { _ = loom_clock_timeline_step(handle, [1, place], 16, &scratch, scratch.count * 8) }
        released.removeAll()
    }

    private func step(_ input: [UInt64], changes: Int) -> (id: UInt64, completions: [(token: UInt64, finished: Bool)]) {
        if handle == 0 { handle = loom_clock_timeline_new() }
        if !released.isEmpty { giveBackDroppedPlaces() }
        let capacity = 5 + 4 * running + 6 * changes
        if reply.count < capacity { reply = [UInt64](repeating: 0, count: capacity) }
        guard loom_clock_timeline_step(handle, input, input.count * 8, &reply, capacity * 8) == LOOM_BRIDGE_DONE else {
            preconditionFailure("the clock refused a call")
        }
        running = Int(reply[3])
        let updates = Int(reply[0]), models = Int(reply[1])
        var batch: [LoomAnimationUpdate] = []
        swap(&batch, &shown)
        batch.removeAll(keepingCapacity: true)
        for entry in 0 ..< updates + models {
            let at = 5 + 2 * entry
            let layer = held[Int(reply[at] >> 8)]!
            let property: LoomAnimationProperty
            switch reply[at] & 0xff {
            case 0: property = .positionX
            case 1: property = .positionY
            default: property = .opacity
            }
            let value = Double(bitPattern: reply[at + 1])
            if entry < updates {
                layer.presentation[property] = value
                batch.append(LoomAnimationUpdate(layer: layer, property: property, value: value))
            } else {
                layer.model[property] = value
            }
        }
        swap(&batch, &shown)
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
            if change.completion != nil || change.timing != nil {
                lastToken += 1
                (token, tokens[lastToken]) = (lastToken, (change.timing == nil ? nil : change.layer, change.completion))
            }
            let place = change.layer.timeline === self ? givePlace(to: change.layer) : nil
            change.words(place: place ?? .max, token: token, into: &input)
            guard let place else { continue }
            held[Self.index(of: place)] = change.layer
            if change.timing != nil { change.layer.running += 1 }
        }
        let result = step(input, changes: transaction.changes.count)
        if !shown.isEmpty {
            render(shown)
            shown.removeAll(keepingCapacity: true)
        }
        let finished = result.completions.map { (entry: tokens.removeValue(forKey: $0.token), success: $0.finished) }
        for (entry, _) in finished {
            guard let layer = entry?.layer, layer.timeline === self else { continue }
            layer.running -= 1
            letGo(layer)
        }
        for change in transaction.changes where change.layer.timeline === self { letGo(change.layer) }
        for (entry, success) in finished { entry?.done?(success) }
    }
}

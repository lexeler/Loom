import Foundation
import LoomCore

struct LoomSwipeValue: Equatable {
    enum Kind { case point, size, number, translation, scale }

    var kind: Kind
    var a: CGFloat
    var b: CGFloat = 0
    var c: CGFloat = 0

    static func tolerance(_ kind: Kind) -> CGFloat {
        switch kind {
        case .point, .size, .translation: return 0.02
        case .number: return 0.001
        case .scale: return 0.0001
        }
    }
}

enum LoomSwipePart: Hashable {
    case row
    case strip
    case surface
    case slot(Int)
    case background(Int)
    case icon(Int)
    case title(Int)
}

enum LoomSwipeProperty: String {
    case position
    case bounds
    case opacity
    case cornerRadius
    case transform
    case contentScale = "sublayerTransform.scale"
}

struct LoomSwipeTrack {
    private(set) var count = 0
    private(set) var first = LoomSwipeValue(kind: .number, a: 0)
    private(set) var last = LoomSwipeValue(kind: .number, a: 0)
    private(set) var isScalar = true
    private var tolerance: CGFloat = 0
    private var anchor = 0
    private var constant = true
    private var origin = LoomSwipeValue(kind: .number, a: 0)
    private var low = LoomSwipeTrack.lowest
    private var high = LoomSwipeTrack.highest
    private var kept: [(step: Int, value: LoomSwipeValue)] = []

    private static let lowest = LoomSwipeValue(kind: .number, a: -.infinity, b: -.infinity, c: -.infinity)
    private static let highest = LoomSwipeValue(kind: .number, a: .infinity, b: .infinity, c: .infinity)

    init(_ value: LoomSwipeValue) { feed(value) }

    var animates: Bool { !constant && count > 1 }
    var values: [LoomSwipeValue] { [first] + kept.map(\.value) + [last] }
    var steps: [Int] { [0] + kept.map(\.step) + [count - 1] }

    static func keyTimes(_ steps: [Int], duration: Int) -> [Double] {
        let whole = Double(max(1, duration))
        return steps.map { Double($0) / whole }
    }

    func keyPath(_ property: LoomSwipeProperty) -> String {
        guard isScalar else { return property.rawValue }
        switch first.kind {
        case .point: return property.rawValue + ".x"
        case .size: return "bounds.size.width"
        case .translation: return "transform.translation.x"
        case .number, .scale: return property.rawValue
        }
    }

    mutating func feed(_ value: LoomSwipeValue) {
        let step = count
        count += 1
        if step == 0 {
            tolerance = LoomSwipeValue.tolerance(value.kind)
            first = value
            origin = value
            last = value
            return
        }
        if constant {
            if value == first {
                last = value
                return
            }
            constant = false
        }
        if isScalar && (value.b != first.b || value.c != first.c) { isScalar = false }
        let previous = step - 1
        if previous > anchor {
            let d = CGFloat(previous - anchor), t = tolerance
            low.a = max(low.a, (last.a - t - origin.a) / d); high.a = min(high.a, (last.a + t - origin.a) / d)
            low.b = max(low.b, (last.b - t - origin.b) / d); high.b = min(high.b, (last.b + t - origin.b) / d)
            low.c = max(low.c, (last.c - t - origin.c) / d); high.c = min(high.c, (last.c + t - origin.c) / d)
        }
        let d = CGFloat(step - anchor)
        let a = (value.a - origin.a) / d, b = (value.b - origin.b) / d, c = (value.c - origin.c) / d
        if !(a >= low.a && a <= high.a && b >= low.b && b <= high.b && c >= low.c && c <= high.c) {
            anchor = previous
            origin = last
            kept.append((previous, last))
            low = Self.lowest
            high = Self.highest
        }
        last = value
    }
}

struct LoomSwipeScene {
    static let frameRate = LoomSwipeRun.frameRate

    struct IconChange: Equatable {
        let step: Int
        let index: Int
        let playing: Bool
    }

    struct Simulation {
        var motion: LoomSwipeMotion
        var steps: Int
        var tracks: ContiguousArray<LoomSwipeTrack>
        var iconChanges: [IconChange]
    }

    let layout: LoomSwipeLayout
    let hasRow: Bool
    let hasSurface: Bool
    let stripFollowsRow: Bool
    let surfaceFollowsRow: Bool
    let rowOrigin: CGPoint

    func emit(_ motion: LoomSwipeMotion, _ put: (LoomSwipePart, LoomSwipeProperty, LoomSwipeValue) -> Void) {
        let header = layout.header(motion)
        let offset = header.offset, strip = header.strip
        if hasRow { put(.row, .transform, LoomSwipeValue(kind: .translation, a: offset)) }
        let origin = stripFollowsRow
            ? CGPoint(x: strip.minX - offset, y: strip.minY)
            : CGPoint(x: rowOrigin.x + strip.minX, y: rowOrigin.y + strip.minY)
        put(.strip, .position, LoomSwipeValue(kind: .point, a: origin.x, b: origin.y))
        put(.strip, .bounds, LoomSwipeValue(kind: .size, a: strip.width, b: strip.height))
        if hasSurface {
            put(.surface, .opacity, LoomSwipeValue(kind: .number, a: header.surfaceOpacity))
            if !surfaceFollowsRow { put(.surface, .transform, LoomSwipeValue(kind: .translation, a: offset)) }
        }
        for i in layout.buttons.indices {
            let g = layout.buttonFrame(motion, i, distance: header.distance)
            put(.slot(i), .position, LoomSwipeValue(kind: .point, a: g.slot.midX, b: g.slot.midY))
            put(.slot(i), .bounds, LoomSwipeValue(kind: .size, a: g.slot.width, b: g.slot.height))
            put(.slot(i), .opacity, LoomSwipeValue(kind: .number, a: g.opacity))
            put(.slot(i), .contentScale, LoomSwipeValue(kind: .scale, a: g.scale >= 0.999 ? 1 : g.scale))
            put(.background(i), .position, LoomSwipeValue(kind: .point, a: g.background.minX, b: g.background.minY))
            put(.background(i), .bounds, LoomSwipeValue(kind: .size, a: g.background.width, b: g.background.height))
            put(.background(i), .cornerRadius, LoomSwipeValue(kind: .number, a: g.radius))
            put(.icon(i), .position, LoomSwipeValue(kind: .point, a: g.icon.minX, b: g.icon.minY))
            put(.icon(i), .bounds, LoomSwipeValue(kind: .size, a: g.icon.width, b: g.icon.height))
            put(.title(i), .position, LoomSwipeValue(kind: .point, a: g.title.minX, b: g.title.minY))
            put(.title(i), .bounds, LoomSwipeValue(kind: .size, a: g.title.width, b: g.title.height))
            put(.title(i), .opacity, LoomSwipeValue(kind: .number, a: g.titleOpacity))
        }
    }

    func simulate(_ initial: LoomSwipeMotion, horizon: Int, animatedIcons: [Int], playing initialPlaying: [Bool]) -> Simulation {
        var motion = initial
        var tracks: ContiguousArray<LoomSwipeTrack> = []
        tracks.reserveCapacity(5 + 12 * layout.buttons.count)
        emit(motion) { _, _, value in tracks.append(LoomSwipeTrack(value)) }
        var playing = initialPlaying
        var iconChanges: [IconChange] = []
        var steps = 0

        func advance(_ didAdvance: (LoomSwipeMotion) -> Void) {
            while !motion.isAtRest && steps < horizon {
                motion.advance(by: 1 / Self.frameRate)
                steps += 1
                didAdvance(motion)
                for index in animatedIcons {
                    let next = motion.playsIcon(index, in: layout, playing: playing[index])
                    if next != playing[index] {
                        playing[index] = next
                        iconChanges.append(IconChange(step: steps, index: index, playing: next))
                    }
                }
            }
        }

        if #available(macOS 10.14.4, *) {
            var buffer = tracks.mutableSpan
            advance { motion in
                var i = 0
                emit(motion) { _, _, value in
                    buffer[i].feed(value)
                    i += 1
                }
            }
        } else {
            advance { motion in
                var i = 0
                emit(motion) { _, _, value in
                    tracks[i].feed(value)
                    i += 1
                }
            }
        }
        return Simulation(motion: motion, steps: steps, tracks: tracks, iconChanges: iconChanges)
    }
}

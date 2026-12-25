#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomCoreAnimation
import LoomNavigation

enum LoomRunValue {
    case number(CGFloat)
    case point(CGPoint)
    case size(CGSize)
    case transform(LoomTransform3D)
    case color(LoomColor)
    case stops([Double])
    case image(LoomPixelImage)
    case path(LoomShapePath)

    func moved(to other: LoomRunValue, by part: CGFloat) -> LoomRunValue {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * part }
        switch (self, other) {
        case let (.number(a), .number(b)): return .number(mix(a, b))
        case let (.point(a), .point(b)): return .point(CGPoint(x: mix(a.x, b.x), y: mix(a.y, b.y)))
        case let (.size(a), .size(b)): return .size(CGSize(width: mix(a.width, b.width), height: mix(a.height, b.height)))
        case let (.transform(a), .transform(b)): return .transform(a.interpolated(to: b, by: part))
        case let (.color(a), .color(b)):
            let from = LoomLayerRaster.channels(a), to = LoomLayerRaster.channels(b)
            let red = mix(from.red, to.red), green = mix(from.green, to.green), blue = mix(from.blue, to.blue)
            return .color(LoomColor.loomSRGB(red: red, green: green, blue: blue, alpha: mix(from.alpha, to.alpha)))
        case let (.stops(a), .stops(b)) where a.count == b.count:
            return .stops(zip(a, b).map { $0 + ($1 - $0) * Double(part) })
        case let (.path(a), .path(b)):
            return .path(a.moved(to: b, by: part) ?? (part < 1 ? a : b))
        default:
            return part < 1 ? self : other
        }
    }
}

enum LoomRunTarget {
    case position, size, width, height, transform, opacity, cornerRadius, background, fill, strokeEnd, endPoint, locations, contents, path, transition, arrival, expiry
}

struct LoomLayerStill {
    let image: LoomPixelImage
    let frame: CGRect
}

struct LoomLayerFade: Equatable {
    let image: LoomPixelImage?
    let frame: CGRect
    let part: CGFloat
}

public struct LoomContentsFade: Equatable {
    public let start: Double
    public let progress: Double
}

struct LoomRunPose: Equatable {
    var position: CGPoint?
    var offset = CGPoint.zero
    var size: CGSize?
    var width: CGFloat?
    var height: CGFloat?
    var transform: LoomTransform?
    var opacity: Double?
    var cornerRadius: CGFloat?
    var background: LoomColor?
    var fill: LoomColor?
    var strokeEnd: CGFloat?
    var endPoint: CGPoint?
    var locations: [Double]?
    var contents: LoomPixelImage?
    var path: LoomShapePath?
    var transition: LoomLayerFade?
    var arrival: LoomContentsFade?

    mutating func apply(_ value: LoomRunValue, to target: LoomRunTarget, additive: Bool) {
        switch (target, value) {
        case let (.position, .point(point)) where additive: offset = CGPoint(x: offset.x + point.x, y: offset.y + point.y)
        case let (.position, .point(point)): position = point
        case let (.size, .size(next)): size = next
        case let (.width, .number(next)): width = max(0, next)
        case let (.height, .number(next)): height = max(0, next)
        case let (.transform, .transform(next)): transform = LoomTransform(a: next.m11, b: next.m12, c: next.m21, d: next.m22, tx: next.m41, ty: next.m42)
        case let (.opacity, .number(next)): opacity = min(1, max(0, Double(next)))
        case let (.cornerRadius, .number(next)): cornerRadius = max(0, next)
        case let (.background, .color(next)): background = next
        case let (.fill, .color(next)): fill = next
        case let (.strokeEnd, .number(next)): strokeEnd = min(1, max(0, next))
        case let (.endPoint, .point(next)): endPoint = next
        case let (.locations, .stops(next)): locations = next
        case let (.contents, .image(next)): contents = next
        case let (.path, .path(next)): path = next
        default: break
        }
    }
}

enum LoomRunCurves {
    typealias Sample = (from: Int, to: Int, fraction: Double)

    static func samples(_ frames: LoomKeyframes, count: Int, track: String, timeline: LoomTiming?) -> (Double) -> Sample? {
        guard let timeline else {
            let segments = LoomKeyframeSegments(count: count, in: frames, named: track)
            return { segments.sample(at: $0) }
        }
        var eased = frames
        (eased.times, eased.curves, eased.trackCurves, eased.timing) = (nil, nil, [:], timeline)
        var straight = frames
        (straight.curves, straight.trackCurves, straight.timing) = (nil, [:], .named("linear"))
        let warp = LoomKeyframeTrack([0, 1], in: eased), segments = LoomKeyframeSegments(count: count, in: straight)
        return { segments.sample(at: warp.value(at: $0)) }
    }

    static func progress(_ curve: LoomCurve) -> (Double) -> Sample? {
        let timeline = LoomAnimationTimeline(), layer = timeline.makeLayer(), duration = curve.duration
        timeline.commit(at: 0) { $0.set(layer, .positionX, to: 0) }
        let timing = LoomCurve(kind: curve.kind, duration: duration, delay: 0)
        timeline.commit(at: 0) { $0.set(layer, .positionX, to: 1, timing: timing) }
        return { part in
            guard part > 0 else { return (0, 1, 0) }
            timeline.advance(to: part * duration)
            return (0, 1, part < 1 ? layer.presentation.positionX : 1)
        }
    }
}

struct LoomLayerRun {
    let key: String
    let target: LoomRunTarget
    let values: [LoomRunValue]
    var sample: (Double) -> LoomRunCurves.Sample? = { _ in nil }
    var additive = false
    var discrete = false
    var begin: Double
    var duration: Double
    var offset: Double = 0
    var repeats = false
    var fillsBefore = false
    var fillsAfter = false
    var removes = true
    var snapshot: LoomLayerStill?
    var completion: (() -> Void)?

    func hasEnded(at now: Double) -> Bool { !repeats && now - begin + offset >= duration }

    func value(at now: Double) -> LoomRunValue? {
        guard !values.isEmpty, duration > 0 else { return nil }
        let elapsed = now - begin + offset
        if elapsed < 0 { return fillsBefore ? values.first : nil }
        if hasEnded(at: now), !fillsAfter { return nil }
        let turns = elapsed / duration
        let part = repeats ? turns - turns.rounded(.down) : min(1, turns)
        if discrete { return values[min(values.count - 1, max(0, Int(part * Double(values.count))))] }
        guard let found = sample(part), values.indices.contains(found.from), values.indices.contains(found.to) else { return values.last }
        return values[found.from].moved(to: values[found.to], by: CGFloat(found.fraction))
    }
}

final class LoomLayerRuns: LoomHostMotionPlayer {
    private(set) weak var layer: SimpleLayer?
    private var runs: [LoomLayerRun] = []
    private(set) var pose = LoomRunPose()
    private var attached = false

    init(_ layer: SimpleLayer) { self.layer = layer }

    static func of(_ layer: SimpleLayer) -> LoomLayerRuns {
        if let runs = layer.runs { return runs }
        let runs = LoomLayerRuns(layer)
        layer.runs = runs
        return runs
    }

    var keys: [String] { runs.filter { $0.target != .expiry }.map(\.key) }

    func removeAll() {
        let gone = take { _ in true }
        refresh()
        discardIfIdle()
        gone.forEach { $0() }
    }

    func add(_ run: LoomLayerRun) {
        let replaced = take { $0.key == run.key }
        runs.append(run)
        attached = attached || layer?.isAttached == true
        refresh()
        LoomHostMotion.play(self)
        replaced.forEach { $0() }
    }

    func remove(_ key: String) {
        let gone = take { $0.key == key }
        refresh()
        discardIfIdle()
        gone.forEach { $0() }
    }

    func advance(to time: TimeInterval) -> Bool {
        guard let layer else {
            take { _ in true }.forEach { $0() }
            return false
        }
        let now = LoomHostMotion.now(), inside = layer.isAttached
        let lost = attached && !inside
        attached = inside
        var done = take { lost || ($0.removes && $0.hasEnded(at: now)) }
        for index in runs.indices where runs[index].hasEnded(at: now) {
            guard let completion = runs[index].completion else { continue }
            runs[index].completion = nil
            done.append(completion)
        }
        refresh()
        discardIfIdle()
        done.forEach { $0() }
        let later = LoomHostMotion.now()
        return runs.contains { !$0.hasEnded(at: later) && (inside || !$0.repeats) }
    }

    private func take(_ matches: (LoomLayerRun) -> Bool) -> [() -> Void] {
        var gone: [() -> Void] = []
        runs.removeAll { run in
            guard matches(run) else { return false }
            run.completion.map { gone.append($0) }
            return true
        }
        return gone
    }

    private func discardIfIdle() {
        if runs.isEmpty, layer?.runs === self { layer?.runs = nil }
    }

    private func refresh() {
        let now = LoomHostMotion.now()
        var next = LoomRunPose()
        for run in runs {
            guard let value = run.value(at: now) else { continue }
            if run.target == .transition, case let .number(part) = value {
                next.transition = LoomLayerFade(image: run.snapshot?.image, frame: run.snapshot?.frame ?? .null, part: part)
            } else if run.target == .arrival, case let .number(part) = value {
                next.arrival = LoomContentsFade(start: run.begin, progress: Double(part))
            } else {
                next.apply(value, to: run.target, additive: run.additive)
            }
        }
        guard next != pose else { return }
        pose.arrival = next.arrival
        guard next != pose else {
            layer?.redraw()
            return
        }
        pose = next
        layer?.changed()
    }
}
#endif

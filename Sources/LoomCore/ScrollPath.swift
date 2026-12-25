import Foundation

public struct LoomScrollPath: Equatable {
    public struct Pose: Equatable {
        public var x: CGFloat = 0
        public var y: CGFloat = 0
        public var scale: CGFloat = 1
        public var opacity: CGFloat = 1
    }

    public struct Track: Equatable {
        public let times: [TimeInterval]
        public let moves: [CGPoint]
        public let scales: [CGFloat]?
        public let opacities: [CGFloat]?
    }

    public let offset: CGFloat
    public let stops: [CGFloat]
    public let poses: [Pose]

    public init?(_ value: Value) {
        guard case let .record(fields) = value, let offset = fields["offset"]?.asFiniteDouble,
              let stops = LoomScrollPath.numbers(fields["at"]), !stops.isEmpty,
              zip(stops, stops.dropFirst()).allSatisfy({ $0 < $1 }) else { return nil }
        var poses = [Pose](repeating: Pose(), count: stops.count)
        for (name, key) in [("x", \Pose.x), ("y", \Pose.y), ("scale", \Pose.scale), ("opacity", \Pose.opacity)] {
            guard let value = fields[name], value != .null else { continue }
            guard let list = LoomScrollPath.numbers(value), list.count == stops.count else { return nil }
            for index in list.indices { poses[index][keyPath: key] = list[index] }
        }
        self.offset = CGFloat(offset)
        self.stops = stops
        self.poses = poses
    }

    private static func numbers(_ value: Value?) -> [CGFloat]? {
        guard let list = value?.asList else { return nil }
        let numbers = list.compactMap { $0.asFiniteDouble.map { CGFloat($0) } }
        return numbers.count == list.count ? numbers : nil
    }

    public func pose(at offset: CGFloat) -> Pose {
        guard let next = stops.firstIndex(where: { $0 > offset }) else { return poses[poses.count - 1] }
        guard next > 0 else { return poses[0] }
        let from = poses[next - 1], to = poses[next]
        let part = (offset - stops[next - 1]) / (stops[next] - stops[next - 1])
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * part }
        return Pose(x: mix(from.x, to.x), y: mix(from.y, to.y), scale: mix(from.scale, to.scale), opacity: mix(from.opacity, to.opacity))
    }

    public func track(times: [TimeInterval], offsets: [CGFloat], origin: CGFloat, stepped: Bool) -> Track? {
        let way = LoomGlideFollow.keyframes(times: times, offsets: offsets, origin: origin, kinks: stepped ? [] : stops, base: 0) { $0 }
        let every = way.values.map { pose(at: $0) }
        guard way.times.count > 1 else { return nil }
        let kept = every.indices.filter { $0 == 0 || $0 == every.count - 1 || every[$0 - 1] != every[$0] || every[$0 + 1] != every[$0] }
        return track(times: kept.map { way.times[$0] }, poses: kept.map { every[$0] })
    }

    public func rest(at offset: CGFloat) -> Track? {
        let shown = pose(at: offset)
        return track(times: [0, 1], poses: [shown, shown])
    }

    private func track(times: [TimeInterval], poses shown: [Pose]) -> Track? {
        let base = pose(at: offset)
        guard shown.contains(where: { $0 != base }) else { return nil }
        let scales = base.scale > 0 && shown.contains { $0.scale != base.scale }
        let opacities = shown.contains { $0.opacity != base.opacity }
        return Track(times: times, moves: shown.map { CGPoint(x: $0.x - base.x, y: $0.y - base.y) },
                     scales: scales ? shown.map { $0.scale / base.scale } : nil,
                     opacities: opacities ? shown.map(\.opacity) : nil)
    }
}

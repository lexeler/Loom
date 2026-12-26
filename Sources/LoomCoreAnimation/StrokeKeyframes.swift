public enum StrokeKeyframes {
    public struct Easing: Equatable, Sendable {
        public let x1: Double
        public let y1: Double
        public let x2: Double
        public let y2: Double

        public init?(x1: Double, y1: Double, x2: Double, y2: Double) {
            guard x1.isFinite, y1.isFinite, x2.isFinite, y2.isFinite else { return nil }
            guard (0...1).contains(x1), (0...1).contains(x2) else { return nil }
            self.x1 = x1
            self.y1 = y1
            self.x2 = x2
            self.y2 = y2
        }

        public static let easeIn = Easing(x1: 0.42, y1: 0, x2: 1, y2: 1)!
        public static let easeOut = Easing(x1: 0, y1: 0, x2: 0.58, y2: 1)!
        public static let easeInOut = Easing(x1: 0.42, y1: 0, x2: 0.58, y2: 1)!
    }

    public enum Segment: Equatable, Sendable {
        case hold
        case linear
        case eased(Easing)
    }
}

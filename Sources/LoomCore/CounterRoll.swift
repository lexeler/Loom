import Foundation
import LoomCoreAnimation

public struct LoomCounterRoll {
    public struct Line: Equatable {
        public let segments: [LoomCounterText.Segment]
        public let offsets: [Double]
        public let advances: [Double]
        public let width: Double
        public let origin: Double

        public init?(segments: [LoomCounterText.Segment], edges: [Double], width: Double, origin: Double) {
            guard edges.count == segments.count + 1 else { return nil }
            self.segments = segments
            offsets = Array(edges.dropLast())
            advances = zip(edges.dropFirst(), edges).map { $0 - $1 }
            self.width = width
            self.origin = origin
        }
    }

    public struct Glyph {
        public let text: String
        public let x: Double
        public let advance: Double
        public let pose: LoomContentPose
    }

    package struct Plan {
        package struct Glyph: Equatable {
            package let segment: LoomCounterText.Segment
            package var position: CGPoint
            package var animates: Bool

            package init(segment: LoomCounterText.Segment, position: CGPoint, animates: Bool = false) {
                self.segment = segment
                self.position = position
                self.animates = animates
            }

            fileprivate func stands(at other: CGPoint) -> Bool { abs(position.x - other.x) < 0.01 && abs(position.y - other.y) < 0.01 }
        }

        package enum Step: Equatable {
            case keep(Int)
            case revive(Int, replacing: Int?)
            case enter(replacing: Int?)
        }

        package let direction: Double
        package let removed: [Int]
        package let steps: [Step]

        package init(from old: [Glyph], leaving: [Glyph], to next: [Glyph], animated: Bool, reversed: Bool) {
            let match = LoomCounterText.Match(old.map(\.segment.text), next.map(\.segment.text))
            direction = LoomCounterText.isNondecreasing(from: old.map(\.segment), to: next.map(\.segment)) != reversed ? 1 : -1
            removed = match.removed
            func left(_ i: Int, at position: CGPoint) -> Glyph { Glyph(segment: old[i].segment, position: position, animates: true) }
            var leaving = animated ? leaving + match.removed.map { left($0, at: old[$0].position) } : []
            steps = next.enumerated().map { j, glyph in
                if let i = match.kept(j) { return .keep(i) }
                let replaced = match.replaced(j)
                guard animated else { return .enter(replacing: replaced) }
                let revived = leaving.firstIndex { $0.animates && $0.segment == glyph.segment && $0.stands(at: glyph.position) }
                if let i = replaced {
                    if revived == nil, old[i].animates { return .keep(i) }
                    leaving.append(left(i, at: glyph.position))
                }
                guard let revived else { return .enter(replacing: replaced) }
                leaving.remove(at: revived)
                return .revive(revived, replacing: replaced)
            }
        }
    }

    private struct Slide {
        let distance: Double
        let start: Double
    }

    private struct Piece {
        var segment: LoomCounterText.Segment
        var x: Double
        var advance: Double
        var slides: [Slide] = []
        var from = LoomContentPose.rest
        var to = LoomContentPose.rest
        var start = -Double.infinity
    }

    public static let timing = LoomAnimationTiming(kind: .bezier(0.3, 0, 0.2, 1), duration: 0.42, delay: 0)

    private var line: Line
    private var current: [Piece]
    private var outgoing: [Piece] = []
    private var slides: [Slide] = []
    private var end = -Double.infinity

    public init(_ line: Line) {
        self.line = line
        current = line.segments.indices.map { Self.piece(line, $0) }
    }

    package static func slide(from old: Double, to new: Double, widest: Double) -> Double? {
        let distance = old - new
        return distance != 0 && abs(distance) <= widest ? distance : nil
    }

    public func isRunning(at time: Double) -> Bool { time < end }

    public func glyphs(at time: Double) -> [Glyph] {
        let shift = Self.shift(slides, time)
        let gone = outgoing.lazy.filter { Self.moves($0, time) }
        return (Array(gone) + current).map { piece in
            Glyph(text: piece.segment.text, x: piece.x + Self.shift(piece.slides, time) + shift, advance: piece.advance, pose: Self.pose(piece, time))
        }
    }

    public mutating func change(to next: Line, reversed: Bool, at time: Double) {
        guard !current.isEmpty else {
            current = next.segments.indices.map { Self.piece(next, $0) }
            line = next
            return
        }
        outgoing.removeAll { !Self.moves($0, time) }
        slides.removeAll { !Self.runs($0.start, time) }
        if let distance = Self.slide(from: line.origin, to: next.origin, widest: max(line.width, next.width)) {
            slides.append(Slide(distance: distance, start: time))
        }
        let old = current, pieces = next.segments.indices.map { Self.piece(next, $0) }
        func planned(_ pieces: [Piece]) -> [Plan.Glyph] {
            pieces.map { Plan.Glyph(segment: $0.segment, position: CGPoint(x: $0.x + $0.advance / 2, y: 0), animates: Self.moves($0, time)) }
        }
        let plan = Plan(from: planned(old), leaving: planned(outgoing), to: planned(pieces), animated: true, reversed: reversed)
        func replace(_ i: Int?, by piece: Piece) {
            if let i { leave(Self.moved(old[i], to: piece, at: time, keepsText: true), plan.direction, at: time) }
        }
        for i in plan.removed { leave(old[i], plan.direction, at: time) }
        current = zip(plan.steps, pieces).map { step, piece in
            switch step {
            case let .keep(i):
                return Self.moved(old[i], to: piece, at: time)
            case let .revive(i, replaced):
                replace(replaced, by: piece)
                return Self.animated(outgoing.remove(at: i), to: .rest, at: time)
            case let .enter(replaced):
                replace(replaced, by: piece)
                var entering = piece
                entering.from = Self.pose(plan.direction)
                entering.start = time
                return entering
            }
        }
        line = next
        end = time + Self.timing.duration
    }

    private mutating func leave(_ piece: Piece, _ direction: Double, at time: Double) {
        outgoing.append(Self.animated(piece, to: Self.pose(-direction), at: time))
    }

    private static func piece(_ line: Line, _ i: Int) -> Piece {
        Piece(segment: line.segments[i], x: line.offsets[i], advance: line.advances[i])
    }

    private static func moved(_ piece: Piece, to next: Piece, at time: Double, keepsText: Bool = false) -> Piece {
        var piece = piece
        let centre = piece.x + piece.advance / 2
        if !keepsText { (piece.segment, piece.advance) = (next.segment, next.advance) }
        piece.x = next.x + (next.advance - piece.advance) / 2
        piece.slides.removeAll { !runs($0.start, time) }
        let distance = centre - (piece.x + piece.advance / 2)
        if distance != 0 { piece.slides.append(Slide(distance: distance, start: time)) }
        return piece
    }

    private static func animated(_ piece: Piece, to pose: LoomContentPose, at time: Double) -> Piece {
        var piece = piece
        piece.from = Self.pose(piece, time)
        piece.to = pose
        piece.start = time
        return piece
    }

    private static func pose(_ distance: Double) -> LoomContentPose {
        LoomContentPose(offset: distance * TextRollModel.offsetFactor, scale: TextRollModel.minScale, opacity: 0)
    }

    private static func pose(_ piece: Piece, _ time: Double) -> LoomContentPose {
        piece.from.mixed(piece.to, timing.progress(at: time - piece.start))
    }

    private static func shift(_ slides: [Slide], _ time: Double) -> Double {
        slides.reduce(0) { $0 + $1.distance * (1 - timing.progress(at: time - $1.start)) }
    }

    private static func moves(_ piece: Piece, _ time: Double) -> Bool { runs(piece.start, time) }

    private static func runs(_ start: Double, _ time: Double) -> Bool { time < start + timing.duration }
}

#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public struct LoomShownMask: Equatable {
    public var frame: CGRect
    public var radius: CGFloat
    public let isInverted: Bool
    public var fade: [Double]?
}

final class LoomLayerKeyframeMask {
    private static let farthest = 1e6

    private let layer = SimpleLayer()
    private let plan: LoomKeyframeMaskPlan
    private let tracks: [(name: String, track: LoomKeyframeTrack)]

    init?(_ frames: LoomKeyframes, on target: SimpleLayer) {
        guard frames.values.keys.contains(where: LoomKeyframes.maskTracks.contains), target.mask == nil else { return nil }
        var frames = frames
        frames.values = frames.values.filter { LoomKeyframes.maskTracks.contains($0.key) && !$0.value.isEmpty }.mapValues { $0.map(Self.bounded) }
        let size = CGSize(width: Self.bounded(target.bounds.width), height: Self.bounded(target.bounds.height))
        plan = LoomKeyframeMaskPlan(frames, bounds: CGRect(origin: .zero, size: size), ySign: target.hasFlippedSublayers ? -1 : 1)
        tracks = plan.tracks.map { ($0.name, LoomKeyframeTrack($0.values, in: frames, named: $0.name)) }
        layer.name = LoomKeyframeMirrorSampling.maskName
        layer.cornerCurve = plan.corner == .continuous ? .continuous : plan.corner == .circular ? .circular : target.cornerCurve
        layer.backgroundColor = plan.inverted ? nil : .black
        layer.borderWidth = CGFloat(plan.ring)
        rest()
        target.mask = layer
    }

    func rest() { place(plan.bounds.size, plan.position, plan.radius) }

    func show(at progress: Double) {
        var size = plan.bounds.size, position = plan.position, radius = plan.radius
        for (name, track) in tracks {
            let value = Self.bounded(track.value(at: progress))
            switch name {
            case "maskWidth": size.width = CGFloat(value)
            case "maskHeight": size.height = CGFloat(value)
            case "maskRadius": radius = value
            case "maskX": position.x += CGFloat(value)
            default: position.y += CGFloat(value)
            }
        }
        place(size, position, radius)
    }

    private func place(_ size: CGSize, _ position: CGPoint, _ radius: Double) {
        layer.bounds.size = CGSize(width: max(0, size.width), height: max(0, size.height))
        layer.position = position
        layer.cornerRadius = CGFloat(max(0, radius))
    }

    static func bounded<Number: BinaryFloatingPoint>(_ value: Number) -> Number {
        value.isFinite ? min(Number(farthest), max(-Number(farthest), value)) : 0
    }
}

public extension SimpleLayer {
    var shownMask: LoomShownMask? {
        guard let mask, runs?.pose.transition == nil else { return nil }
        if let slotFade { return slotFade.shownFade.map { LoomShownMask(frame: slotFade.runFrame, radius: 0, isInverted: false, fade: $0) } }
        guard mask.name == LoomKeyframeMirrorSampling.maskName else { return nil }
        let ring = mask.borderWidth, outer = mask.runFrame
        let size = CGSize(width: max(0, outer.width - 2 * ring), height: max(0, outer.height - 2 * ring))
        let frame = CGRect(x: outer.midX - size.width / 2, y: outer.midY - size.height / 2, width: size.width, height: size.height)
        return LoomShownMask(frame: frame, radius: max(0, mask.cornerRadius - ring), isInverted: mask.backgroundColor == nil)
    }

    var shownCut: LoomShownMask? {
        guard masksToBounds, shownContent != nil, shownCornerRadius > 0, maskedCorners == .all else { return nil }
        return LoomShownMask(frame: CGRect(origin: .zero, size: runFrame.size), radius: shownCornerRadius, isInverted: false)
    }
}

public extension LoomHostView {
    var shownMask: LoomShownMask? { (backing as? LoomViewLayer)?.shownMask }
    var shownCut: LoomShownMask? { (backing as? LoomViewLayer)?.shownCut }
    var shownCornerRadius: CGFloat { (backing as? LoomViewLayer)?.shownCornerRadius ?? cornerRadius }
}
#endif

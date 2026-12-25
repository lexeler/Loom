#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

public enum LoomHostedKeyframes {
    public static let tracks: [String] = LoomHostedKeyframePlan.tracks
    public static let strokeMaskName = "loom.hostedStrokeMask"
    private static let clipMaskName = "loom.hostedClipMask"

    @discardableResult
    public static func run(_ value: Value, on layer: SimpleLayer, key: String, timing: LoomTiming? = nil, color: ((Double) -> LoomColor)? = nil, completion: (() -> Void)? = nil) -> Bool {
        let gradient = layer as? LoomGradientLayer
        let surface: LoomHostedSurface = gradient.map { LoomHostedSurface.gradient(stops: $0.colors?.count) } ?? (layer is LoomShapeLayer ? .shape : .plain)
        guard let plan = LoomHostedKeyframePlan(value, on: surface, colored: color != nil) else { return false }
        if let gradient {
            if case let .points(points)? = plan.samples(of: "endPoint"), let point = points.last { gradient.endPoint = point }
            if case let .stops(stops)? = plan.samples(of: "gradientStops"), let last = stops.last { gradient.locations = last.map { NSNumber(value: $0) } }
        }
        var mask: LoomShapeLayer?
        if plan.samples(of: "strokeEnd") != nil {
            guard let shape = plan.stroke.flatMap({ strokeMask($0, on: layer) }) else { return false }
            mask = shape
        }
        let now = LoomHostMotion.now(), timeline = timing ?? plan.timeline
        let begin = plan.startsLater ? (plan.frames.since ?? now) + plan.frames.delay : now
        for (index, channel) in plan.channels.enumerated() {
            let host: SimpleLayer = channel.track == "strokeEnd" ? (mask ?? layer) : layer
            let values = values(channel.samples, color: color)
            var run = LoomLayerRun(channel.keyPath, values: values, begin: begin, duration: plan.frames.duration,
                                   sample: LoomRunCurves.samples(plan.frames, count: values.count, track: channel.track, timeline: timeline))
            run.additive = channel.additive
            run.fillsBefore = plan.fill == .backwards || plan.fill == .both
            run.fillsAfter = plan.fill == .forwards || plan.fill == .both
            run.removes = !plan.keeps
            if index == plan.channels.count - 1, let completion { run.completion = { _ in completion() } }
            LoomLayerRuns.of(host).add(run, forKey: plan.name(of: channel, key: key))
        }
        guard let mask else { return true }
        layer.mask = mask
        guard let lifetime = plan.strokeMaskLifetime else { return true }
        var expiry = LoomLayerRun(LoomRunProperty.expiry, values: [], begin: now, duration: lifetime)
        expiry.completion = { [weak layer, weak mask] _ in
            guard let layer, let mask, layer.mask === mask else { return }
            layer.mask = nil
        }
        LoomLayerRuns.of(layer).add(expiry, forKey: LoomRunProperty.expiry)
        return true
    }

    private static func values(_ samples: LoomHostedKeyframePlan.Samples, color: ((Double) -> LoomColor)?) -> [LoomRunValue] {
        switch samples {
        case let .numbers(numbers): return numbers.map { .number(CGFloat($0)) }
        case let .points(points): return points.map { .plain(.point($0)) }
        case let .sizes(sizes): return sizes.map { .plain(.size($0)) }
        case let .transforms(transforms): return transforms.map { .plain(.transform($0)) }
        case let .colors(progress): return color.map { make in progress.map { .plain(.color(make($0))) } } ?? []
        case let .stops(stops): return stops.map { .plain(.numbers($0)) }
        }
    }

    private static func strokeMask(_ stroke: LoomHostedKeyframePlan.Stroke, on layer: SimpleLayer) -> LoomShapeLayer? {
        guard layer.mask == nil || layer.mask?.name == strokeMaskName, layer.bounds.width > 0, let path = LoomShapePath(data: stroke.path) else { return nil }
        let scale = stroke.scale(width: layer.bounds.width)
        let shape = LoomShapeLayer()
        shape.name = strokeMaskName
        shape.frame = CGRect(origin: .zero, size: layer.bounds.size)
        shape.path = path.scaled(by: scale)
        shape.fillColor = nil
        shape.strokeColor = .black
        shape.lineWidth = CGFloat(stroke.lineWidth) * scale
        shape.lineCap = .round
        shape.lineJoin = .round
        return shape
    }
}

public extension LoomHostedKeyframes {
    static func clip(_ layer: SimpleLayer, size: CGSize, style: LoomRecord) {
        guard let value = style["corners"], let corners = LoomCornerGeometry(value, fallback: 0) else { return }
        let known = (layer.mask as? LoomShapeLayer).flatMap { $0.name == clipMaskName ? $0 : nil }
        let mask = known ?? LoomShapeLayer()
        mask.name = clipMaskName
        let path = LoomShapePath(rounded: CGRect(origin: .zero, size: size), corners: corners.fitted(to: size))
        let (duration, curve) = LoomCurve.parse(style["animation"] ?? .null)
        if path == mask.path && duration > 0 { return }
        let from = mask.shownPath
        mask.removeAnimation(forKey: "path")
        mask.path = path
        if layer.mask !== mask { layer.mask = mask }
        guard let from, from != path, duration > 0, let curve, curve.duration > 0 else { return }
        LoomLayerRuns.of(mask).add(LoomLayerRun(curve, "path", from: .path(from), to: .path(path), at: LoomHostMotion.now()), forKey: "path")
    }

    static func transition(_ spec: LoomRecord, on layer: SimpleLayer, key: String) {
        guard let fade = LoomHostedFade(spec) else { return }
        let timing = fade.timing ?? .named("linear")
        let frames = LoomKeyframes(values: [:], duration: fade.duration, timing: timing)
        let still = LoomLayerRaster.snapshot(layer)
        let parts = [0, 1].map { LoomRunValue.fade(LoomLayerFade(image: still?.image, frame: still?.frame ?? .null, part: $0)) }
        LoomLayerRuns.of(layer).add(LoomLayerRun(LoomRunProperty.transition, values: parts, begin: LoomHostMotion.now(), duration: fade.duration,
                                                 sample: LoomRunCurves.samples(frames, count: 2, track: "fade", timeline: nil)), forKey: key)
    }

    static func sequence(_ spec: LoomRecord, frames: [LoomPixelImage], on layer: SimpleLayer, key: String) {
        layer.removeAnimation(forKey: key)
        guard let pictures = LoomHostedPictures(spec, count: frames.count) else { layer.contents = nil; return }
        layer.contents = frames[pictures.shown]
        guard let playback = pictures.playback else { return }
        var run = LoomLayerRun("contents", values: frames.map { .image($0) }, begin: playback.since ?? LoomHostMotion.now(), duration: playback.duration)
        run.discrete = true
        run.repeats = playback.repeats
        run.removes = !playback.repeats
        run.offset = playback.offset ?? 0
        LoomLayerRuns.of(layer).add(run, forKey: key)
    }
}

extension LoomNativeMotion {
    private static let exitKeys = ["loom.retire", "loom.retireScale", "loom.retireSlide"]
    private static let exitEnd = "loom.retired"

    private static func play(_ keyPath: String, _ pace: LoomHostedMotion.Pace, for duration: Double, from: Any, to: Any, on layer: SimpleLayer, key: String, stays: Bool = false) {
        layer.apply(pace.curve(over: duration), keyPath: keyPath, from: from, to: to, key: key, removeOnCompletion: !stays, additive: keyPath == "position")
    }

    private static func scaled(_ factor: CGFloat, in layer: SimpleLayer, pivot: CGPoint? = nil) -> LoomTransform3D {
        let c = LoomHostedMotion.center(of: layer.bounds.size, anchor: layer.anchorPoint, pivot: pivot), scale = min(100, max(0, factor))
        return LoomTransform3D.identity.translatedBy(x: c.x, y: c.y, z: 0).scaledBy(x: scale, y: scale, z: 1).translatedBy(x: -c.x, y: -c.y, z: 0)
    }

    private static func isFlipped(_ view: LoomHostView) -> Bool { view.superview?.isFlipped ?? true }

    func appear(_ view: LoomHostView, springPivot: () -> CGPoint?) {
        guard let motion = LoomHostedMotion(entering: enter, of: owner, size: view.bounds.size, flipped: Self.isFlipped(view)), let layer = view.layer else { return }
        let duration = bounded(motion.duration)
        if let slide = motion.slide { Self.play("position", slide.pace, for: duration, from: slide.offset, to: CGPoint.zero, on: layer, key: "loom.appear") }
        if let scale = motion.scale {
            let from = Self.scaled(scale.factor, in: layer, pivot: scale.aroundPivot ? springPivot() : nil)
            Self.play("transform", scale.pace, for: duration, from: from, to: layer.affineTransform, on: layer, key: "loom.appear")
        }
        if let fade = motion.fade { Self.play("opacity", .timing(fade.timing), for: bounded(fade.duration), from: 0, to: layer.opacity, on: layer, key: "loom.appearOpacity") }
    }

    func leave(_ view: LoomHostView, completion: @escaping () -> Void) {
        guard let exit, let layer = view.layer else { return completion() }
        let motion = LoomHostedMotion(leaving: exit, of: owner, size: view.bounds.size, flipped: Self.isFlipped(view))
        let duration = bounded(motion.duration), fading = bounded(motion.fade?.duration ?? 0)
        if let slide = motion.slide { Self.play("position", slide.pace, for: duration, from: CGPoint.zero, to: slide.offset, on: layer, key: "loom.retireSlide", stays: true) }
        if let fade = motion.fade { Self.play("opacity", .timing(fade.timing), for: fading, from: layer.shownOpacity, to: 0, on: layer, key: "loom.retire", stays: true) }
        if let scale = motion.scale {
            Self.play("transform", scale.pace, for: duration, from: layer.affineTransform, to: Self.scaled(scale.factor, in: layer), on: layer, key: "loom.retireScale", stays: true)
        }
        var end = LoomLayerRun(LoomRunProperty.expiry, values: [], begin: LoomHostMotion.now(), duration: max(duration, fading))
        end.completion = { [weak layer] _ in
            for key in Self.exitKeys { layer?.removeAnimation(forKey: key) }
            completion()
        }
        LoomLayerRuns.of(layer).add(end, forKey: Self.exitEnd)
    }

    static func move(_ view: LoomHostView, to frame: CGRect, curve: LoomCurve?) { LoomViewSlot(view).move(to: frame, curve: curve) }

    static func stay(_ view: LoomHostView) {
        if view.wantsLayer { view.layer?.removeAnimation(forKey: exitEnd) }
    }
}
#endif

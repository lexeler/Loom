import Foundation

public struct GlassTabLens {
    public static let lift = 16.0

    public let rect: CGRect
    public let size: CGSize
    public let fullHeight: Double
    public let optics: Double
    public let progress: Double

    public init(rect: CGRect, size: CGSize, optics: Double, progress: Double) {
        self.rect = rect
        self.size = size
        self.optics = min(1, max(0, optics))
        self.progress = min(1, max(0, progress))
        fullHeight = Double(size.height) + Self.lift * (1 - self.progress)
    }

    public var iconOpacity: Double { min(1, 4 * optics) }
    public var magnification: Double { 1 + 0.16 * progress }
    public var innerShadow: (drop: Double, blur: Double, opacity: Double) { (7 * optics, 3 * optics, 0.06 * optics) }

    public static func wholePixels(_ rect: CGRect, scale: Double) -> [Int] {
        func first(_ v: CGFloat) -> Int { Int((Double(v) * scale - 0.5 - 1e-6).rounded(.up)) }
        return [first(rect.minX), first(rect.minY), first(rect.maxX), first(rect.maxY)]
    }

    public func missedEdges(scale: Double, origin: [Int], size: [Int]) -> [[Int]] {
        let p = Self.wholePixels(rect, scale: scale)
        let x0 = p[0] - origin[0], y0 = p[1] - origin[1], x1 = p[2] - origin[0], y1 = p[3] - origin[1]
        let left = max(0, x0 - 1), top = max(0, y0 - 1), right = min(size[0], x1 + 1), bottom = min(size[1], y1 + 1)
        return [[left, top, x0 - left, bottom - top], [x1, top, right - x1, bottom - top], [left, top, right - left, y0 - top], [left, y1, right - left, bottom - y1]]
            .filter { $0[0] >= 0 && $0[1] >= 0 && $0[2] > 0 && $0[3] > 0 && $0[0] + $0[2] <= size[0] && $0[1] + $0[3] <= size[1] }
    }

    private func mix(_ from: Double, _ to: Double) -> Double { from + (to - from) * optics }

    private func shape(canvas: [Double], scale: Double) -> MetalGlassScene? {
        guard size.width > 0, size.height > 0,
              var s = MetalGlassControlScenes.lens(frame: CGRect(origin: rect.origin, size: size), canvas: canvas, scale: scale) else { return nil }
        s.shapeTransform = [Double(rect.minX), Double(rect.minY), Double(rect.width / size.width), Double(rect.height / size.height)]
        s.renderOptions.pyramidCoversStretch = true
        return s
    }

    public func scene(canvas: [Double], scale: Double) -> MetalGlassScene? {
        guard var s = shape(canvas: canvas, scale: scale) else { return nil }
        let h = fullHeight, r = h / 2
        s.inputs.numbers[.innerRefractionAmount] = -0.15 * h
        s.inputs.numbers[.innerRefractionHeight] = 0.10 * h
        s.inputs.numbers[.shadowAmount] = 0.25 * h
        s.inputs.numbers[.keyFillHighlightEffectOffset] = -2 / max(2, scale)
        for (name, start) in Self.resting { s.inputs.numbers[name] = mix(start, s.inputs.numbers[name] ?? start) }
        if var fill = s.inputs.colors["ShadowColorMatrixFillColor"], fill.count == 4 {
            fill[3] *= optics
            s.inputs.colors["ShadowColorMatrixFillColor"] = fill
        }
        s.inputs.shadowOffset = [0, mix(8, 7)]
        if var rim = s.rim {
            rim.diffuseAmountScale *= optics
            rim.diffuseHeightScale *= optics
            rim.diffuseSpreadScale *= optics
            rim.keyColor[3] *= optics
            rim.fillColor[3] *= optics
            rim.opacity *= optics
            s.rim = rim
        }
        if var f = s.foreground {
            f.refractionHeight = max(1e-3, mix(16, 0))
            f.refractionOffset = mix(-3.3, 0)
            f.aberrationAmount = mix(0, h / 19)
            f.aberrationHeight = max(1e-3, mix(6.6, 0))
            f.aberrationOffset = mix(0, r / 0.9)
            f.aberrationAngle = mix(.pi / 2, f.aberrationAngle)
            f.edgeStart = mix(0, -0.4 * r)
            f.edgeOpacityEnd = mix(1, 0)
            s.foreground = f
        }
        return s
    }

    private static let resting: KeyValuePairs<MetalGlassNumber, Double> = [
        .bleedDistance0: 0, .blurDistance0: 0, .faceOpacity: 0, .innerRefractionAmount: 0, .innerRefractionHeight: 0, .keyFillHighlightAmount: 0.4,
        .keyFillHighlightEffectOffset: 0, .keyFillHighlightHeight: 0, .keyFillHighlightSpread: 5 * .pi / 12, .keyFillHighlightSpreadSDR: 5 * .pi / 12,
        .maxHeadroom: 1.2, .refractionDistance0: 0, .ringShadowBlurRadius: 1, .ringShadowMask: 1, .ringShadowOffset: 0, .ringShadowOpacity: 0,
        .ringShadowStrokeWidth: 0, .shadowAmount: 0, .shadowRadius: 0]

    private func displacement(_ amount: Double, height: Double, ovalization: Double, canvas: [Double], scale: Double) -> GlassSegmentedPasses.Displacement? {
        guard height > 0, var s = shape(canvas: canvas, scale: scale) else { return nil }
        s.elements[0].gradientOvalization = ovalization
        return GlassSegmentedPasses.Displacement(scene: s, lens: rect, height: height, amount: Float(amount * scale), flex: 1)
    }

    public func backdrop(canvas: [Double], scale: Double) -> GlassSegmentedPasses.Displacement? {
        guard progress > 0, var step = displacement(9 * progress, height: fullHeight * 36 / 70, ovalization: 0.5, canvas: canvas, scale: scale) else { return nil }
        step.inside = true
        return step
    }

    public func icons(canvas: [Double], scale: Double) -> [GlassSegmentedPasses.Displacement] {
        guard optics > 0 else { return [] }
        let r = fullHeight / 2
        return [displacement(-17.5 * optics, height: 11.2, ovalization: 0.5, canvas: canvas, scale: scale),
                displacement(-0.4 * r * optics, height: 0.32 * r * optics, ovalization: 0, canvas: canvas, scale: scale)].compactMap { $0 }
    }
}

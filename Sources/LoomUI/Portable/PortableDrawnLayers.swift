#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry
import LoomNavigation

public final class LoomGradientLayer: SimpleLayer {
    public enum Kind { case axial, radial, conic }

    struct Look: Equatable {
        var type: Kind
        var colors: [LoomColor]
        var locations: [Double]?
        var start: CGPoint
        var end: CGPoint
        var radius: CGFloat
        var corners: CACornerMask
        var size: CGSize
        var scale: CGFloat
    }

    public var type = Kind.axial { didSet { if type != oldValue { changed() } } }
    public var colors: [LoomColor]? { didSet { changed() } }
    public var locations: [NSNumber]? { didSet { changed() } }
    public var startPoint = CGPoint(x: 0.5, y: 0) { didSet { if startPoint != oldValue { changed() } } }
    public var endPoint = CGPoint(x: 0.5, y: 1) { didSet { if endPoint != oldValue { changed() } } }
    private var drawn: (look: Look, image: LoomPixelImage?)?

    override var drawsItself: Bool { true }

    var shownLocations: [Double]? {
        let stops = locations?.map(\.doubleValue)
        guard case let .numbers(played)? = runs?.pose.plain("locations", over: .numbers(stops ?? [])) else { return stops }
        return played
    }

    var look: Look {
        var (colors, start, end) = (colors ?? [], startPoint, endPoint)
        if let pose = runs?.pose {
            if case let .colors(played)? = pose.plain("colors", over: .colors(colors)) { colors = played }
            if case let .point(played)? = pose.plain("startPoint", over: .point(start)) { start = played }
            if case let .point(played)? = pose.plain("endPoint", over: .point(end)) { end = played }
        }
        return Look(type: type, colors: colors, locations: shownLocations, start: start, end: end, radius: shownCornerRadius, corners: maskedCorners, size: runFrame.size, scale: max(1, contentsScale))
    }

    override var drawnContent: (image: LoomPixelImage, frame: CGRect)? {
        let look = look
        guard !look.colors.isEmpty else { return nil }
        if drawn?.look != look { drawn = (look, LoomLayerRaster.gradient(look)) }
        return drawn?.image.map { ($0, CGRect(origin: .zero, size: look.size)) }
    }

    override func modelValue(of property: String) -> LoomRunValue? {
        switch property {
        case "colors": return .plain(.colors(colors ?? []))
        case "locations": return .plain(.numbers(locations?.map(\.doubleValue) ?? []))
        case "startPoint": return .plain(.point(startPoint))
        case "endPoint": return .plain(.point(endPoint))
        default: return super.modelValue(of: property)
        }
    }
}

public final class LoomShapeLayer: SimpleLayer {
    struct Look: Equatable {
        var path: LoomShapePath
        var fill: LoomColor?
        var stroke: LoomColor?
        var lineWidth: CGFloat
        var cap: LoomStrokeCap
        var join: LoomStrokeJoin
        var miterLimit: CGFloat
        var rule: LoomPathFillRule
        var strokeStart: CGFloat
        var strokeEnd: CGFloat
        var scale: CGFloat
    }

    public var path: LoomShapePath? { didSet { if path != oldValue { changed() } } }
    public var fillColor: LoomColor? = .black { didSet { changed() } }
    public var strokeColor: LoomColor? { didSet { changed() } }
    public var lineWidth: CGFloat = 1 { didSet { if lineWidth != oldValue { changed() } } }
    public var lineCap = LoomStrokeCap.butt { didSet { if lineCap != oldValue { changed() } } }
    public var lineJoin = LoomStrokeJoin.miter { didSet { if lineJoin != oldValue { changed() } } }
    public var miterLimit: CGFloat = 10 { didSet { if miterLimit != oldValue { changed() } } }
    public var fillRule = LoomPathFillRule.winding { didSet { if fillRule != oldValue { changed() } } }
    public var strokeStart: CGFloat = 0 { didSet { if strokeStart != oldValue { changed() } } }
    public var strokeEnd: CGFloat = 1 { didSet { if strokeEnd != oldValue { changed() } } }
    private var drawn: (look: Look, content: (image: LoomPixelImage, frame: CGRect)?)?

    override var drawsItself: Bool { true }

    var shownPath: LoomShapePath? { runs?.pose.path ?? path }

    var look: Look? {
        guard let shown = shownPath else { return nil }
        let pose = runs?.pose
        return Look(path: shown, fill: pose?.color("fillColor", over: fillColor) ?? fillColor, stroke: pose?.color("strokeColor", over: strokeColor) ?? strokeColor,
                    lineWidth: pose?.number("lineWidth", over: lineWidth) ?? lineWidth, cap: lineCap, join: lineJoin, miterLimit: pose?.number("miterLimit", over: miterLimit) ?? miterLimit,
                    rule: fillRule, strokeStart: pose?.number("strokeStart", over: strokeStart, in: 0 ... 1) ?? strokeStart, strokeEnd: pose?.number("strokeEnd", over: strokeEnd, in: 0 ... 1) ?? strokeEnd, scale: max(1, contentsScale))
    }

    var roundedCut: LoomShapePath.Rounded? {
        guard strokeColor == nil, sublayers?.isEmpty != false, mask == nil, shownOpacity == 1, placedTransform.isIdentity, let look, look.fill?.alpha == 1 else { return nil }
        let scrolled = playedScroll ?? .zero
        return look.path.rounded.map { LoomShapePath.Rounded(rect: $0.rect.offsetBy(dx: runFrame.minX + scrolled.x, dy: runFrame.minY + scrolled.y), corners: $0.corners) }
    }

    override var drawnContent: (image: LoomPixelImage, frame: CGRect)? {
        guard let look else { return nil }
        if drawn?.look != look { drawn = (look, LoomLayerRaster.shape(look)) }
        guard let scrolled = playedScroll, let content = drawn?.content else { return drawn?.content }
        return (content.image, content.frame.offsetBy(dx: scrolled.x, dy: scrolled.y))
    }

    override func modelValue(of property: String) -> LoomRunValue? {
        switch property {
        case "path": return path.map { .path($0) }
        case "fillColor": return .plain(.color(fillColor ?? .clear))
        case "strokeColor": return .plain(.color(strokeColor ?? .clear))
        case "lineWidth": return .number(lineWidth)
        case "miterLimit": return .number(miterLimit)
        case "strokeStart": return .number(strokeStart)
        case "strokeEnd": return .number(strokeEnd)
        default: return super.modelValue(of: property)
        }
    }
}

extension LoomShapePath {
    private static let circle: CGFloat = 0.5522847498307936

    init(polygon points: [CGPoint]) {
        self.init()
        guard let first = points.first else { return }
        elements = [.move(first)] + points.dropFirst().map { .line($0) } + [.close]
    }

    init(rounded rect: CGRect, corners: LoomCornerGeometry) {
        self.init()
        defer { rounded = Rounded(rect: rect, corners: corners) }
        let k = 1 - Self.circle
        let tl = corners.topLeading, tr = corners.topTrailing, br = corners.bottomTrailing, bl = corners.bottomLeading
        let (l, t, r, b) = (rect.minX, rect.minY, rect.maxX, rect.maxY)
        elements = [.move(CGPoint(x: l + tl, y: t)), .line(CGPoint(x: r - tr, y: t)),
                    .curve(CGPoint(x: r - tr * k, y: t), CGPoint(x: r, y: t + tr * k), CGPoint(x: r, y: t + tr)),
                    .line(CGPoint(x: r, y: b - br)),
                    .curve(CGPoint(x: r, y: b - br * k), CGPoint(x: r - br * k, y: b), CGPoint(x: r - br, y: b)),
                    .line(CGPoint(x: l + bl, y: b)),
                    .curve(CGPoint(x: l + bl * k, y: b), CGPoint(x: l, y: b - bl * k), CGPoint(x: l, y: b - bl)),
                    .line(CGPoint(x: l, y: t + tl)),
                    .curve(CGPoint(x: l, y: t + tl * k), CGPoint(x: l + tl * k, y: t), CGPoint(x: l + tl, y: t)),
                    .close]
    }

    mutating func add(ellipseIn rect: CGRect) {
        let across = rect.width / 2 * Self.circle, down = rect.height / 2 * Self.circle
        let right = CGPoint(x: rect.maxX, y: rect.midY), bottom = CGPoint(x: rect.midX, y: rect.maxY)
        let left = CGPoint(x: rect.minX, y: rect.midY), top = CGPoint(x: rect.midX, y: rect.minY)
        elements.append(.move(right))
        elements.append(.curve(CGPoint(x: right.x, y: right.y + down), CGPoint(x: bottom.x + across, y: bottom.y), bottom))
        elements.append(.curve(CGPoint(x: bottom.x - across, y: bottom.y), CGPoint(x: left.x, y: left.y + down), left))
        elements.append(.curve(CGPoint(x: left.x, y: left.y - down), CGPoint(x: top.x - across, y: top.y), top))
        elements.append(.curve(CGPoint(x: top.x + across, y: top.y), CGPoint(x: right.x, y: right.y - down), right))
        elements.append(.close)
    }

    init?(data: String) {
        let builder = LoomShapePathBuilder()
        guard LoomPathData.parse(data, into: builder) else { return nil }
        self = builder.path
    }

    func mapped(_ transform: (CGPoint) -> CGPoint) -> LoomShapePath {
        var next = LoomShapePath()
        next.elements = elements.map { element in
            switch element {
            case let .move(point): return .move(transform(point))
            case let .line(point): return .line(transform(point))
            case let .curve(first, second, end): return .curve(transform(first), transform(second), transform(end))
            case .close: return .close
            }
        }
        return next
    }

    func scaled(by scale: CGFloat) -> LoomShapePath { mapped { CGPoint(x: $0.x * scale, y: $0.y * scale) } }

    func moved(to other: LoomShapePath, by part: CGFloat) -> LoomShapePath? {
        guard elements.count == other.elements.count else { return nil }
        func mix(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * part, y: a.y + (b.y - a.y) * part) }
        var next = LoomShapePath()
        for (from, to) in zip(elements, other.elements) {
            switch (from, to) {
            case let (.move(a), .move(b)): next.elements.append(.move(mix(a, b)))
            case let (.line(a), .line(b)): next.elements.append(.line(mix(a, b)))
            case let (.curve(a, b, c), .curve(d, e, f)): next.elements.append(.curve(mix(a, d), mix(b, e), mix(c, f)))
            case (.close, .close): next.elements.append(.close)
            default: return nil
            }
        }
        return next
    }
}

private final class LoomShapePathBuilder: LoomPathSink {
    private(set) var path = LoomShapePath()
    private var current = CGPoint.zero

    func pathMove(_ point: CGPoint) {
        path.elements.append(.move(point))
        current = point
    }

    func pathLine(_ point: CGPoint) {
        path.elements.append(.line(point))
        current = point
    }

    func pathCurve(_ point: CGPoint, control1: CGPoint, control2: CGPoint) {
        path.elements.append(.curve(control1, control2, point))
        current = point
    }

    func pathQuad(_ point: CGPoint, control: CGPoint) {
        func third(_ from: CGPoint) -> CGPoint { CGPoint(x: from.x + (control.x - from.x) * 2 / 3, y: from.y + (control.y - from.y) * 2 / 3) }
        path.elements.append(.curve(third(current), third(point), point))
        current = point
    }

    func pathClose() { path.elements.append(.close) }
}

public extension LoomImageOptions {
    func cornerPath(in rect: CGRect) -> LoomShapePath {
        LoomShapePath(rounded: rect, corners: LoomCornerGeometry(topLeading: topLeft, topTrailing: topRight, bottomLeading: bottomLeft, bottomTrailing: bottomRight).fitted(to: rect.size))
    }
}

public extension SimpleLayer {
    var maskCorners: LoomCornerGeometry? {
        guard let cut = (mask as? LoomShapeLayer)?.roundedCut, cut.rect == CGRect(origin: .zero, size: runFrame.size) else { return nil }
        return cut.corners
    }

    var cutCorners: LoomCornerGeometry? {
        if let maskCorners { return maskCorners }
        guard shownCornerRadius > 0 else { return nil }
        let radii = maskedCorners.radii(shownCornerRadius)
        return LoomCornerGeometry(topLeading: radii.topLeft, topTrailing: radii.topRight, bottomLeading: radii.bottomLeft, bottomTrailing: radii.bottomRight)
    }
}

public extension LoomPathFillRule {
    static var nonZero: LoomPathFillRule { .winding }
}

public extension LoomEffects {
    static func shapeLayer(scale: CGFloat) -> LoomShapeLayer {
        let layer = LoomShapeLayer()
        layer.contentsScale = scale
        return layer
    }

    static func gradientLayer(scale: CGFloat) -> LoomGradientLayer {
        let layer = LoomGradientLayer()
        layer.contentsScale = scale
        return layer
    }

    static func vectorPath(_ data: StaticString) -> LoomShapePath? { LoomShapePath(data: data.description) }

    static func polygonPath(_ points: [CGPoint]) -> LoomShapePath { LoomShapePath(polygon: points) }

    static func ellipsesPath(_ rects: [CGRect]) -> LoomShapePath {
        var path = LoomShapePath()
        for rect in rects { path.add(ellipseIn: rect) }
        return path
    }
}
#endif

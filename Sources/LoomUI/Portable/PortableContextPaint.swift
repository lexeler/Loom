#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry

public typealias CGPath = LoomShapePath

public extension LoomShapePath {
    init(roundedRect rect: CGRect, cornerWidth: CGFloat, cornerHeight: CGFloat, transform: CGAffineTransform?) {
        self.init()
        let rect = rect.standardized
        let width = max(0, min(cornerWidth, rect.width / 2)), height = max(0, min(cornerHeight, rect.height / 2))
        guard width > 0, height > 0 else {
            add(rect: rect)
            if let transform { self = mapped { $0.applying(transform) } }
            return
        }
        let across = width * (1 - 0.5522847498307936), down = height * (1 - 0.5522847498307936)
        let (l, t, r, b) = (rect.minX, rect.minY, rect.maxX, rect.maxY)
        elements = [
            .move(CGPoint(x: l + width, y: t)), .line(CGPoint(x: r - width, y: t)),
            .curve(CGPoint(x: r - across, y: t), CGPoint(x: r, y: t + down), CGPoint(x: r, y: t + height)),
            .line(CGPoint(x: r, y: b - height)),
            .curve(CGPoint(x: r, y: b - down), CGPoint(x: r - across, y: b), CGPoint(x: r - width, y: b)),
            .line(CGPoint(x: l + width, y: b)),
            .curve(CGPoint(x: l + across, y: b), CGPoint(x: l, y: b - down), CGPoint(x: l, y: b - height)),
            .line(CGPoint(x: l, y: t + height)),
            .curve(CGPoint(x: l, y: t + down), CGPoint(x: l + across, y: t), CGPoint(x: l + width, y: t)),
            .close,
        ]
        if let transform { self = mapped { $0.applying(transform) } }
    }

    init(ellipseIn rect: CGRect, transform: CGAffineTransform?) {
        self.init()
        add(ellipseIn: rect.standardized)
        if let transform { self = mapped { $0.applying(transform) } }
    }

    internal mutating func add(rect: CGRect) {
        elements += [.move(rect.origin), .line(CGPoint(x: rect.maxX, y: rect.minY)), .line(CGPoint(x: rect.maxX, y: rect.maxY)), .line(CGPoint(x: rect.minX, y: rect.maxY)), .close]
    }
}

public struct LoomContextText {
    enum Storage {
        case point(LoomCoreTextBackend.Label, CGPoint)
        case rect(LoomCoreTextBackend.Label, CGRect)
        case editor(LoomEditorDrawing?, CGPoint, [Picture])
    }

    public typealias Picture = (image: LoomPixelImage, frame: CGRect)

    let storage: Storage

    public init(_ text: LoomCoreTextBackend.Label, at point: CGPoint) {
        storage = .point(text, point)
    }

    public init(_ text: LoomCoreTextBackend.Label, in rect: CGRect) {
        storage = .rect(text, rect)
    }

    public init(_ text: LoomEditorText, at point: CGPoint, pictures: [Picture] = []) {
        storage = .editor(text.drawing, point, pictures)
    }

    public func calibrated(_ enabled: Bool = true) -> LoomContextText { self }
}

public typealias LoomContextPaint = LoomPaintPlan<LoomContextCanvas>

public struct LoomContextCanvas: LoomPaintCanvas {
    public enum Shape {
        case rect(CGRect)
        case ellipse(CGRect)
        case path(CGPath)
    }

    public enum Color {
        case coreGraphics(LoomColor)

        var color: LoomColor {
            switch self {
            case let .coreGraphics(color): return color
            }
        }
    }

    let raster: LoomContextInkRaster

    public func save() { raster.save() }
    public func restore() { raster.restore() }
    public func translate(x: CGFloat, y: CGFloat) { raster.concatenate(LoomTransform(translationX: x, y: y)) }
    public func scale(x: CGFloat, y: CGFloat) { raster.concatenate(LoomTransform(scaleX: x, y: y)) }
    public func concatenate(_ transform: CGAffineTransform) {
        raster.concatenate(LoomTransform(a: transform.a, b: transform.b, c: transform.c, d: transform.d, tx: transform.tx, ty: transform.ty))
    }
    public func clip(to shape: Shape) { raster.clip(to: shape) }
    public func clip(to rect: CGRect, mask: LoomPixelImage) { raster.clip(to: rect, mask: mask) }
    public func setFill(_ color: Color) { raster.state.fill = color.color }
    public func setStroke(_ color: Color) { raster.state.stroke = color.color }
    public func setLine(width: CGFloat) { raster.state.width = width }
    public func setLine(cap: LoomStrokeCap) { raster.state.cap = cap }
    public func setLine(join: LoomStrokeJoin) { raster.state.join = join }
    public func setLine(dash: [CGFloat]) { raster.state.dash = dash }
    public func fill(_ shape: Shape) { raster.fill(shape) }
    public func fill(rect: CGRect) { raster.fill(.rect(rect)) }
    public func stroke(_ shape: Shape, width: CGFloat) { raster.stroke(shape, width: width) }
    public func draw(text: LoomContextText, dirtyRect: CGRect) { raster.draw(text, dirtyRect: dirtyRect) }
    public func draw(ink: LoomContextInk, dirtyRect: CGRect) { raster.draw(ink, dirtyRect: dirtyRect) }
}
#endif

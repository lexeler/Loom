import Foundation
import LoomGeometry

public protocol LoomPaintCanvas {
    associatedtype Shape
    associatedtype Color
    associatedtype Cap
    associatedtype Join
    associatedtype Image
    associatedtype Text
    associatedtype Ink

    func save()
    func restore()
    func translate(x: CGFloat, y: CGFloat)
    func scale(x: CGFloat, y: CGFloat)
    func concatenate(_ transform: CGAffineTransform)
    func clip(to shape: Shape)
    func clip(to rect: CGRect, mask: Image)
    func setFill(_ color: Color)
    func setStroke(_ color: Color)
    func setLine(width: CGFloat)
    func setLine(cap: Cap)
    func setLine(join: Join)
    func setLine(dash: [CGFloat])
    func fill(_ shape: Shape)
    func fill(rect: CGRect)
    func stroke(_ shape: Shape, width: CGFloat)
    func draw(text: Text, dirtyRect: CGRect)
    func draw(ink: Ink, dirtyRect: CGRect)
}

public indirect enum LoomPaintPlan<Canvas: LoomPaintCanvas> {
    public typealias Shape = Canvas.Shape
    public typealias Color = Canvas.Color

    public struct Line {
        let width: CGFloat
        let cap: Canvas.Cap?
        let join: Canvas.Join?
        let dash: [CGFloat]?

        public init(width: CGFloat, cap: Canvas.Cap? = nil, join: Canvas.Join? = nil, dash: [CGFloat]? = nil) {
            self.width = width
            self.cap = cap
            self.join = join
            self.dash = dash
        }
    }

    case group([LoomPaintPlan])
    case isolated([LoomPaintPlan])
    case culled(CGRect, [LoomPaintPlan])
    case clipped(Canvas.Shape, [LoomPaintPlan])
    case transformed(CGAffineTransform, [LoomPaintPlan])
    case fill(Canvas.Shape, Canvas.Color)
    case stroke(Canvas.Shape, Canvas.Color, Line)
    case imageMask(Canvas.Image, CGRect, Canvas.Color)
    case text(Canvas.Text)
    case prepared(Canvas.Ink)

    func replay(on canvas: Canvas, dirtyRect: CGRect) {
        switch self {
        case let .group(children):
            Self.replay(children, on: canvas, dirtyRect: dirtyRect)
        case let .isolated(children):
            canvas.save()
            Self.replay(children, on: canvas, dirtyRect: dirtyRect)
            canvas.restore()
        case let .culled(bounds, children):
            if bounds.intersects(dirtyRect) { Self.replay(children, on: canvas, dirtyRect: dirtyRect) }
        case let .clipped(shape, children):
            canvas.save()
            canvas.clip(to: shape)
            Self.replay(children, on: canvas, dirtyRect: dirtyRect)
            canvas.restore()
        case let .transformed(transform, children):
            canvas.save()
            canvas.concatenate(transform)
            Self.replay(children, on: canvas, dirtyRect: dirtyRect.applying(transform.inverted()))
            canvas.restore()
        case let .fill(shape, color):
            canvas.setFill(color)
            canvas.fill(shape)
        case let .stroke(shape, color, line):
            canvas.setStroke(color)
            canvas.setLine(width: line.width)
            if let cap = line.cap { canvas.setLine(cap: cap) }
            if let join = line.join { canvas.setLine(join: join) }
            if let dash = line.dash { canvas.setLine(dash: dash) }
            canvas.stroke(shape, width: line.width)
        case let .imageMask(image, rect, color):
            let bounds = CGRect(origin: .zero, size: rect.size)
            canvas.save()
            canvas.translate(x: rect.minX, y: rect.maxY)
            canvas.scale(x: 1, y: -1)
            canvas.clip(to: bounds, mask: image)
            canvas.setFill(color)
            canvas.fill(rect: bounds)
            canvas.restore()
        case let .text(text):
            canvas.draw(text: text, dirtyRect: dirtyRect)
        case let .prepared(ink):
            canvas.draw(ink: ink, dirtyRect: dirtyRect)
        }
    }

    private static func replay(_ children: [LoomPaintPlan], on canvas: Canvas, dirtyRect: CGRect) {
        for child in children { child.replay(on: canvas, dirtyRect: dirtyRect) }
    }
}

public typealias LoomContextPaint = LoomPaintPlan<LoomContextCanvas>

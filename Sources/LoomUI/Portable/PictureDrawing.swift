import Foundation
import LoomCore
import LoomGeometry

public struct LoomPictureDrawing {
    public enum Quality { case automatic, none, low, medium, high }
    public enum Blend { case normal, copy, softLight, sourceIn, destinationIn, destinationOut, difference }

    public struct Mask: Equatable {
        public enum Shape {
            case image(LoomPixelImage, Quality)
            case roundedRect(cornerRadius: CGFloat)
            case path(String, box: CGSize)
        }

        public let shape: Shape
        public let rect: CGRect
        public let transform: CGAffineTransform

        public static func == (lhs: Mask, rhs: Mask) -> Bool {
            guard lhs.rect == rhs.rect, lhs.transform == rhs.transform else { return false }
            switch (lhs.shape, rhs.shape) {
            case let (.image(image, quality), .image(other, otherQuality)): return image === other && quality == otherQuality
            case let (.roundedRect(radius), .roundedRect(other)): return radius == other
            case let (.path(data, box), .path(other, otherBox)): return box == otherBox && data == other
            default: return false
            }
        }
    }

    public enum Content {
        case clear(CGRect)
        case fill(LoomColor?, CGRect)
        case ellipse(LoomColor?, CGRect)
        case ellipseStroke(LoomColor?, CGRect, width: CGFloat)
        case image(LoomPixelImage, CGRect, Quality)
        case gradient([LoomColor], locations: [CGFloat]?, from: CGPoint, to: CGPoint)
        case line(LoomCoreTextBackend.Label, CGRect)
    }

    public struct Step {
        public let content: Content
        public let blend: Blend
        public let opacity: CGFloat
        public let transform: CGAffineTransform
        public let masks: [Mask]
    }

    public let size: CGSize
    public let scale: CGFloat
    public let space: LoomColorSpace?
    public let isOpaque: Bool
    public var isHighQuality = true
    public var transform = CGAffineTransform.identity
    public private(set) var masks: [Mask] = []
    public private(set) var steps: [Step] = []

    public init(size: CGSize, scale: CGFloat = 1, space: LoomColorSpace? = nil, isOpaque: Bool = false) {
        (self.size, self.scale, self.space, self.isOpaque) = (size, scale > 0 ? scale : 1, space, isOpaque)
    }

    public var bounds: CGRect { CGRect(origin: .zero, size: size) }
    public var pixelWidth: Int { LoomBitmapPlan.side(size.width, scale: scale) }
    public var pixelHeight: Int { LoomBitmapPlan.side(size.height, scale: scale) }

    public mutating func mirror(horizontally: Bool = false, vertically: Bool = false, about center: CGPoint? = nil) {
        let center = center ?? CGPoint(x: CGFloat(pixelWidth) / scale / 2, y: CGFloat(pixelHeight) / scale / 2)
        transform = CGAffineTransform(a: horizontally ? -1 : 1, b: 0, c: 0, d: vertically ? -1 : 1, tx: horizontally ? center.x * 2 : 0, ty: vertically ? center.y * 2 : 0)
            .concatenating(transform)
    }

    public mutating func isolated(_ draw: (inout LoomPictureDrawing) -> Void) {
        let outer = (transform, masks)
        draw(&self)
        (transform, masks) = outer
    }

    public mutating func clip(to rect: CGRect, mask image: LoomPixelImage, quality: Quality = .automatic) {
        masks.append(Mask(shape: .image(image, quality), rect: rect, transform: transform))
    }

    public mutating func clip(to rect: CGRect, cornerRadius: CGFloat) {
        masks.append(Mask(shape: .roundedRect(cornerRadius: cornerRadius), rect: rect, transform: transform))
    }

    public mutating func clip(to rect: CGRect, path data: String, box: CGSize) {
        masks.append(Mask(shape: .path(data, box: box), rect: rect, transform: transform))
    }

    public mutating func clear(_ rect: CGRect) {
        add(.clear(rect), .normal, 1)
    }

    public mutating func fill(_ rect: CGRect, _ color: LoomColor? = nil, blend: Blend = .normal) {
        add(.fill(color, rect), blend, 1)
    }

    public mutating func fillEllipse(_ rect: CGRect, _ color: LoomColor? = nil, blend: Blend = .normal) {
        add(.ellipse(color, rect), blend, 1)
    }

    public mutating func strokeEllipse(_ rect: CGRect, _ color: LoomColor? = nil, width: CGFloat, blend: Blend = .normal) {
        add(.ellipseStroke(color, rect, width: width), blend, 1)
    }

    public mutating func draw(_ image: LoomPixelImage, in rect: CGRect, quality: Quality = .automatic, blend: Blend = .normal, opacity: CGFloat = 1) {
        add(.image(image, rect, quality), blend, opacity)
    }

    public mutating func drawCentered(_ line: LoomCoreTextBackend.Label, in rect: CGRect) {
        add(.line(line, rect), .normal, 1)
    }

    public mutating func fillGradient(_ colors: [LoomColor], locations: [CGFloat]? = nil, from start: CGPoint, to end: CGPoint) {
        add(.gradient(colors, locations: locations.flatMap { $0.count == colors.count ? $0 : nil }, from: start, to: end), .normal, 1)
    }

    public mutating func fillGradient(_ colors: [LoomColor], in rect: CGRect, degrees: CGFloat) {
        fillGradient(colors, in: rect, angle: degrees * .pi / -180)
    }

    mutating func fillGradient(_ colors: [LoomColor], in rect: CGRect, angle: CGFloat) {
        let outer = transform
        transform = CGAffineTransform(translationX: -rect.midX, y: -rect.midY)
            .concatenating(CGAffineTransform(rotationAngle: angle))
            .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY)).concatenating(outer)
        fillGradient(colors, from: CGPoint(x: 0, y: rect.minY), to: CGPoint(x: 0, y: rect.maxY))
        transform = outer
    }

    private mutating func add(_ content: Content, _ blend: Blend, _ opacity: CGFloat) {
        steps.append(Step(content: content, blend: blend, opacity: opacity, transform: transform, masks: masks))
    }
}

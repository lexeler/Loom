import Foundation

public enum LoomContentsGravity: UInt8, Equatable, Sendable {
    case resize, aspect, fill, center, left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight
}

public enum LoomContentsOverflow {
    public static func placed(_ size: CGSize, gravity: LoomContentsGravity, in bounds: CGRect) -> CGRect {
        var size = size
        if gravity == .aspect || gravity == .fill {
            let x = bounds.width / size.width, y = bounds.height / size.height
            let ratio = gravity == .aspect ? min(x, y) : max(x, y)
            size = CGSize(width: size.width * ratio, height: size.height * ratio)
        }
        var origin = CGPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2)
        switch gravity {
        case .left, .topLeft, .bottomLeft: origin.x = bounds.minX
        case .right, .topRight, .bottomRight: origin.x = bounds.maxX - size.width
        default: break
        }
        switch gravity {
        case .top, .topLeft, .topRight: origin.y = bounds.maxY - size.height
        case .bottom, .bottomLeft, .bottomRight: origin.y = bounds.minY
        default: break
        }
        return CGRect(origin: origin, size: size)
    }

    public static func naturalSize(pixelWidth: CGFloat, pixelHeight: CGFloat, contentsRect: CGRect, scale: CGFloat) -> CGSize {
        let density = max(0.01, scale)
        return CGSize(width: pixelWidth * contentsRect.width / density, height: pixelHeight * contentsRect.height / density)
    }

    public static func area(drawingSize: CGSize?, drawingGravity: LoomContentsGravity?, fills: Bool, pixelWidth: CGFloat,
                            pixelHeight: CGFloat, contentsRect: CGRect, scale: CGFloat, gravity: LoomContentsGravity, bounds: CGRect) -> CGRect? {
        if let drawingSize, let drawingGravity { return placed(drawingSize, gravity: drawingGravity, in: bounds) }
        guard !fills else { return nil }
        let natural = naturalSize(pixelWidth: pixelWidth, pixelHeight: pixelHeight, contentsRect: contentsRect, scale: scale)
        guard natural.width > 0, natural.height > 0 else { return nil }
        return placed(natural, gravity: gravity, in: bounds)
    }

    public static func clips(masksToBounds: Bool, cornerRadius: CGFloat, bounds: CGRect, clip: CGRect) -> Bool {
        let covers = clip.minX >= bounds.minX && clip.minY >= bounds.minY && clip.maxX <= bounds.maxX && clip.maxY <= bounds.maxY
        return masksToBounds && (cornerRadius > 0 || !covers)
    }
}

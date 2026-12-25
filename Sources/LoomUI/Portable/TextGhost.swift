import Foundation
import LoomCore
import LoomCoreAnimation
import LoomGeometry
import LoomNavigation

public final class LoomTextGhost {
    let layer = SimpleLayer()
    private let ink: SimpleLayer?
    private let blurs: Bool
    public private(set) var image: LoomPixelImage?

    public init(_ image: LoomPixelImage? = nil, frame: CGRect = .zero, scale: CGFloat = 0, tint: LoomColor? = nil, blurs: Bool = false, name: String? = nil) {
        ink = tint.map { color in
            let ink = SimpleLayer(frame: CGRect(origin: .zero, size: frame.size))
            if scale > 0 { ink.contentsScale = scale }
            ink.show(image, in: color)
            return ink
        }
        (self.image, self.blurs) = (image, blurs)
        layer.frame = frame
        layer.name = name
        layer.contents = image
        if scale > 0 { layer.contentsScale = scale }
        ink.map(layer.addSublayer)
        if blurs { layer.blur(image, radius: 0) }
    }

    deinit { layer.removeFromSuperlayer() }

    public var frame: CGRect { layer.frame }

    public var opacity: Double {
        get { Double(layer.opacity) }
        set { layer.opacity = Float(newValue) }
    }

    public var tintOpacity: Double {
        get { Double(ink?.opacity ?? 0) }
        set { ink?.opacity = Float(newValue) }
    }

    public var blurRadius: Double = 0 {
        didSet { if blurs, blurRadius != oldValue { layer.blur(image, radius: blurRadius) } }
    }

    public func attach(to host: LoomHost, below other: LoomTextGhost? = nil) {
        guard let parent = (host as? LoomPlatformView)?.layer else { return }
        if let other, other.layer.superlayer === parent { parent.insertSublayer(layer, below: other.layer) } else { parent.addSublayer(layer) }
    }

    public func pose(y: Double, scale: Double) {
        layer.setAffineTransform(CGAffineTransform(a: CGFloat(scale), b: 0, c: 0, d: CGFloat(scale), tx: 0, ty: CGFloat(y)))
    }

    public func mark(_ image: LoomPixelImage) {
        layer.contentsGravity = .center
        layer.contents = image
        self.image = image
    }

    public func center(in rect: CGRect, atLeast size: CGSize? = nil) {
        let size = size.map { CGSize(width: max(rect.width, $0.width), height: max(rect.height, $0.height)) } ?? layer.bounds.size
        layer.frame = CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
    }

    public func motion(_ carrier: String, in host: LoomHost) -> LoomKeyframePlayer.Target {
        .play(carrier, on: layer, flippedParent: (host as? LoomPlatformView)?.isFlipped ?? false)
    }
}

import Foundation
import LoomCore
import LoomGeometry

public final class LoomMenuShadowLayer: CALayer {
    public static let inset = LoomMenuPlacement.shadowInset

    private let shadow = CALayer()
    private let cutout = CAShapeLayer()

    public init(radius: CGFloat, opacity: Float, drop: CGFloat = 0) {
        super.init()
        shadow.shadowColor = CGColor(gray: 0, alpha: 1)
        shadow.shadowOpacity = opacity
        shadow.shadowRadius = radius
        shadow.shadowOffset = CGSize(width: 0, height: drop)
        cutout.fillRule = .evenOdd
        mask = cutout
        addSublayer(shadow)
    }

    public override init(layer: Any) {
        super.init(layer: layer)
    }

    public required init?(coder: NSCoder) { nil }

    func animateOutline(_ frames: [CGRect], radius: CGFloat, times: [NSNumber], duration: Double) {
        let paths = frames.map { rect in
            let corner = LoomMenuPanelLayout.corner(radius, in: rect)
            return CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
        }
        let masks = paths.map { shape -> CGPath in
            let path = CGMutablePath()
            path.addRect(cutout.bounds)
            path.addPath(shape, transform: CGAffineTransform(translationX: shadow.frame.minX, y: shadow.frame.minY))
            return path
        }
        shadow.add(LoomMenuLayerAnimation.keyframe("shadowPath", paths, times, duration), forKey: "unfold")
        cutout.add(LoomMenuLayerAnimation.keyframe("path", masks, times, duration), forKey: "unfold")
    }

    public func update(roundedRect shape: CGRect, cornerRadius: CGFloat) {
        let corner = LoomMenuPanelLayout.corner(cornerRadius, in: shape)
        update(shape: CGPath(roundedRect: shape, cornerWidth: corner, cornerHeight: corner, transform: nil), in: shape)
    }

    public func update(shape: CGPath, in bounds: CGRect) {
        let inset = LoomMenuShadowLayer.inset
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = bounds.insetBy(dx: -inset, dy: -inset)
        cutout.frame = self.bounds
        let path = CGMutablePath()
        path.addRect(self.bounds)
        path.addPath(shape, transform: CGAffineTransform(translationX: inset - bounds.minX, y: inset - bounds.minY))
        cutout.path = path
        shadow.frame = CGRect(x: inset, y: inset, width: bounds.width, height: bounds.height)
        shadow.shadowPath = shape.copy(using: [CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY)])
        CATransaction.commit()
    }
}


internal enum LoomMenuLayerAnimation {
    static func keyframe(_ keyPath: String, _ values: [Any], _ keyTimes: [NSNumber], _ duration: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = keyTimes
        animation.duration = duration
        animation.calculationMode = .linear
        animation.isRemovedOnCompletion = true
        animation.fillMode = .forwards
        return animation
    }

    static func fade() -> CABasicAnimation {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = LoomMenuBubble.fadeStart
        fade.toValue = 1
        fade.duration = LoomMenuBubble.fadeDuration
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        return fade
    }

    static func animateAppearance(layer: CALayer, sublayers: [CALayer], hairline: CALayer, growth: LoomMenuGrowth, look: LoomMenuPanelLook) {
        let duration = LoomMenuBubble.duration
        let restingRadius = layer.cornerRadius
        let keyTimes = growth.fractions.map { NSNumber(value: $0) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        layer.add(keyframe("transform", growth.transforms.map { NSValue(caTransform3D: CATransform3D($0)) }, keyTimes, duration), forKey: "bubbleScale")
        layer.add(keyframe("opacity", growth.opacities.map { NSNumber(value: $0) }, keyTimes, duration), forKey: "bubbleAlpha")
        guard let radii = growth.radii(), let hairlineRadii = growth.radii(of: look.hairline) else { return }
        let animation = keyframe("cornerRadius", radii.map { NSNumber(value: $0) }, keyTimes, duration)
        for item in sublayers + [layer] {
            item.cornerRadius = restingRadius
            item.add(animation, forKey: "bubbleCorner")
        }
        hairline.add(keyframe("cornerRadius", hairlineRadii.map { NSNumber(value: $0) }, keyTimes, duration), forKey: "bubbleCorner")
    }

    static func animateUnfold(layer: CALayer, shadow: LoomMenuShadowLayer?, shape: CGRect, rects: [CGRect], fractions: [Double], opacities: [Double],
                              fade: (starts: [CGPoint], ends: [CGPoint])?, fillColor: CGColor?,
                              targets: [(layer: CALayer, size: CGSize, local: (CGRect) -> CGRect)], radius: CGFloat, duration: Double) {
        let keyTimes = fractions.map { NSNumber(value: $0) }
        let opacityValues = opacities.map { NSNumber(value: $0) }
        var targets = targets
        var masks: [(CALayer, CAShapeLayer)] = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var veil: CAGradientLayer?
        if let fade, let color = fillColor {
            let gradient = CAGradientLayer()
            gradient.frame = shape
            gradient.colors = [color.copy(alpha: 0) ?? color, color]
            let points = fade.starts.map { NSValue(point: $0) }
            let ends = fade.ends.map { NSValue(point: $0) }
            gradient.startPoint = fade.starts[fade.starts.count - 1]
            gradient.endPoint = fade.ends[fade.ends.count - 1]
            gradient.add(keyframe("startPoint", points, keyTimes, duration), forKey: "unfoldFade")
            gradient.add(keyframe("endPoint", ends, keyTimes, duration), forKey: "unfoldFadeEnd")
            layer.addSublayer(gradient)
            targets.append((gradient, shape.size, { $0.offsetBy(dx: -shape.minX, dy: -shape.minY) }))
            veil = gradient
        }
        CATransaction.setCompletionBlock {
            veil?.removeFromSuperlayer()
            for (target, mask) in masks where target.mask === mask { target.mask = nil }
        }
        for (target, size, convert) in targets where target.mask == nil {
            let mask = CAShapeLayer()
            mask.frame = CGRect(origin: .zero, size: size)
            mask.fillColor = CGColor(gray: 0, alpha: 1)
            let paths = rects.map { rect -> CGPath in
                let local = convert(rect)
                let corner = LoomMenuPanelLayout.corner(radius, in: local)
                return CGPath(roundedRect: local, cornerWidth: corner, cornerHeight: corner, transform: nil)
            }
            mask.path = paths.last
            mask.add(keyframe("path", paths, keyTimes, duration), forKey: "unfold")
            target.mask = mask
            masks.append((target, mask))
        }
        layer.add(keyframe("opacity", opacityValues, keyTimes, duration), forKey: "bubbleAlpha")
        if let shadow { shadow.animateOutline(rects.map { $0.offsetBy(dx: -shape.minX, dy: -shape.minY) }, radius: radius, times: keyTimes, duration: duration) }
        CATransaction.commit()
    }

    static func animateTopPanelAppear(_ layer: CALayer, growth: LoomTopPanelGrowth) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.add(fade(), forKey: "opacity")
        let spring = CASpringAnimation(keyPath: "transform")
        spring.mass = LoomTopPanelGrowth.spring.mass
        spring.stiffness = LoomTopPanelGrowth.spring.stiffness
        spring.damping = LoomTopPanelGrowth.spring.damping
        spring.duration = spring.settlingDuration
        spring.timingFunction = CAMediaTimingFunction(name: .linear)
        spring.speed = Float(spring.duration / LoomTopPanelGrowth.seconds)
        spring.fromValue = NSValue(caTransform3D: CATransform3D(growth.from))
        spring.toValue = NSValue(caTransform3D: CATransform3D(growth.to))
        spring.isRemovedOnCompletion = true
        spring.fillMode = .forwards
        layer.add(spring, forKey: "transform")
        CATransaction.commit()
    }
}

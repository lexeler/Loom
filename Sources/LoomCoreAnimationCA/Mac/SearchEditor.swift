import Foundation
import LoomCore

extension LoomSearchEditor {
    package func fadeClear(from: Float, to: Float) {
        let a = CASpringAnimation(keyPath: "opacity")
        a.fromValue = from
        a.toValue = to
        a.mass = 3
        a.stiffness = 1000
        a.damping = 500
        a.duration = 0.5
        a.speed = Float(0.5 / 0.3)
        a.timingFunction = CAMediaTimingFunction(name: .linear)
        a.isRemovedOnCompletion = true
        clear.add(a, forKey: "opacity")
    }
}

extension CGColor {
    package var searchHex: String {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let components = converted(to: space, intent: .defaultIntent, options: nil)?.components,
              components.count == 4 else { return "#00000000" }
        let channels = components.map { Int((min(1, max(0, $0)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x%02x", channels[0], channels[1], channels[2], channels[3])
    }
}

extension CGContext {
    package func recolor(_ image: CGImage, _ color: CGColor) {
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        draw(image, in: rect)
        setBlendMode(.sourceIn)
        setFillColor(color)
        fill(rect)
    }

    package func drawSearchGlyph(_ shape: LoomSearchFieldIcon, color: CGColor, factor: CGFloat) {
        scaleBy(x: factor, y: factor)
        setStrokeColor(color)
        setFillColor(color)
        setLineCap(.round)
        setLineWidth(LoomSearchFieldIcon.lineWidth)
        if shape.isSolid {
            fillEllipse(in: shape.circle)
            setBlendMode(.clear)
        } else {
            strokeEllipse(in: shape.circle)
        }
        for line in shape.lines {
            move(to: line.start)
            addLine(to: line.end)
        }
        strokePath()
    }
}

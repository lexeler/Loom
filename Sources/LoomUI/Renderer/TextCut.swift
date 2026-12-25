import Foundation
import LoomCore

extension LoomTextOutset {
    static func cut(_ text: CGRect, in view: CGSize, outset: @autoclosure () -> CGSize = standard) -> CGRect? {
        guard view.width > 0, view.height > 0 else { return .zero }
        let near = standard
        guard text.minX < -near.width || text.minY < -near.height || text.maxX > view.width + near.width || text.maxY > view.height + near.height else { return nil }
        let outset = outset()
        return CGRect(x: -outset.width, y: -outset.height, width: view.width + outset.width * 2, height: view.height + outset.height * 2)
    }

    static func emojiCut(_ cut: CGRect?, of e: Element) -> CGRect? { e.style.clip || cut?.isEmpty == true ? cut : nil }
}

extension Typesetter.Placed {
    var cut: CGRect? {
        guard let view else { return nil }
        let size = block.size, over = max(0, block.layout.reach - size.width), corner = corner
        return LoomTextOutset.cut(CGRect(x: corner.x - over, y: corner.y, width: size.width + over * 2, height: size.height), in: view, outset: outset)
    }

    private var outset: CGSize {
        LoomTextOutset.fitting(height: block.size.height, lines: zip(block.lineMetrics, block.baselines).lazy.map { ($0, CGFloat($1)) }, figures: backgrounds.map(\.figure))
    }
}

extension HostedText.Placed {
    var cut: CGRect? { LoomTextOutset.cut(hosted.bounds.offsetBy(dx: origin.x, dy: origin.y), in: view) }
}

extension Canvas {
    func cut(to area: CGRect?, _ body: (Canvas) -> Void) {
        guard let area else { return body(self) }
        if !area.isEmpty { clipping(area, Radii(), body) }
    }
}

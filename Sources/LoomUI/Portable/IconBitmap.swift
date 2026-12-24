import Foundation
import LoomCore
import LoomGeometry

protocol LoomIconPaintTarget {
    func save()
    func restore()
    func draw(_ image: LoomPixelImage, in rect: CGRect)
    func clip(_ rect: CGRect, mask: LoomPixelImage)
    func beginLayer()
    func sourceIn()
    func fill(_ rect: CGRect, color: LoomColor)
    func endLayer()
}

public struct LoomIconBitmap {
    public let image: LoomPixelImage
    public let color: LoomColor?

    public var isMask: Bool { color != nil }
    public var bytes: Int { LoomIconImagePlan.bitmapBytes(bytesPerRow: image.bytesPerRow, height: image.height) }

    func paint<T: LoomIconPaintTarget>(on target: T, rect: CGRect, tint: LoomColor?) {
        guard LoomIconDrawPlan.shouldDraw(rect: rect) else { return }
        let fill = tint ?? color
        let mode = LoomIconDrawPlan.paintMode(isMask: isMask, hasFill: fill != nil)
        guard let fill else {
            target.draw(image, in: rect)
            return
        }
        target.save()
        if mode == .mask {
            target.clip(rect, mask: image)
        } else {
            target.beginLayer()
            target.draw(image, in: rect)
            target.sourceIn()
        }
        target.fill(rect, color: fill)
        if mode == .tintedLayer { target.endLayer() }
        target.restore()
    }
}

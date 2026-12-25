import CLoomHost
import Foundation
import LoomCore

final class VoiceBlob {
    static let frame = 1.0 / 60
    var model: LoomVoiceBlobModel

    init(seed: UInt64) { model = LoomVoiceBlobModel(random: LoomVoiceBlobRandom(seed: seed)) }
}

extension Painter {
    private func model(_ e: Element) -> VoiceBlob {
        if let blob = e.renderObject as? VoiceBlob { return blob }
        voiceBlobs += 1
        let blob = VoiceBlob(seed: voiceBlobs &* 0x9E37_79B9_7F4A_7C15)
        e.renderObject = blob
        return blob
    }

    func voiceBlob(_ e: Element, _ c: Canvas, _ bounds: CGRect, _ visible: Area) {
        let s = e.style, blob = model(e)
        blob.model.update(level: s.value, max: s.maxValue, animated: s.animated, ranges: s.blobs, size: bounds.size, reduceMotion: reducesMotion, at: time)
        let shapes = blob.model.shapes(at: time)
        let reach = max(1, shapes.lazy.map(\.scale).max() ?? 0)
        guard reach.isFinite, c.t.area(bounds.insetBy(dx: bounds.width * (1 - reach) / 2, dy: bounds.height * (1 - reach) / 2)).touches(visible) else { return }
        let ink = palette.ink(s.foreground ?? s.tint, "accent")
        for shape in shapes where shape.scale > 0 {
            var canvas = c
            canvas.t = Affine.scale(Double(shape.scale), Double(shape.scale)).then(.translation(Double(bounds.midX), Double(bounds.midY))).then(c.t)
            guard let outline = shape.outline else {
                canvas.fill(CGRect(x: -bounds.width / 2, y: -bounds.width / 2, width: bounds.width, height: bounds.height), Radii(Double(bounds.width) / 2).clamped(bounds.size), ink)
                continue
            }
            loom_path_begin()
            canvas.move(Double(outline.start.x), Double(outline.start.y))
            for curve in outline.curves {
                canvas.cubic(Double(curve.control1.x), Double(curve.control1.y), Double(curve.control2.x), Double(curve.control2.y), Double(curve.end.x), Double(curve.end.y))
            }
            loom_path_close()
            loom_path_fill(ink.faded(Double(shape.opacity) * c.alpha).packed, false)
        }
        if blob.model.isMoving(at: time) { again(VoiceBlob.frame) }
    }
}

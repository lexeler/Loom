#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry

public enum LoomPathFillRule { case winding, evenOdd }

public protocol LoomDrawingContext: AnyObject {
    var boundingBoxOfClipPath: CGRect { get }
    var ctm: CGAffineTransform { get }
    var interpolationQuality: LoomPictureDrawing.Quality { get set }
    func saveGState()
    func restoreGState()
    func translateBy(x: CGFloat, y: CGFloat)
    func scaleBy(x: CGFloat, y: CGFloat)
    func concatenate(_ transform: CGAffineTransform)
    func clip(to rect: CGRect)
    func clip(to rect: CGRect, cornerRadius: CGFloat)
    func clip(to rects: [CGRect])
    func clip(using rule: LoomPathFillRule)
    func addRect(_ rect: CGRect)
    func addRects(_ rects: [CGRect])
    func addPath(_ path: CGPath)
    func beginTransparencyLayer(auxiliaryInfo: Never?)
    func endTransparencyLayer()
    func setAllowsAntialiasing(_ allows: Bool)
    func setShouldAntialias(_ antialiases: Bool)
    func setAllowsFontSmoothing(_ allows: Bool)
    func setShouldSmoothFonts(_ smooths: Bool)
    func makeImage() -> LoomPixelImage?
    func setFillColor(_ color: LoomColor)
    func setBlendMode(_ mode: LoomPictureDrawing.Blend)
    func fill(_ rect: CGRect)
    func clear(_ rect: CGRect)
    func draw(_ image: LoomPixelImage, in rect: CGRect)
}

public extension LoomDrawingContext {
    var scale: CGFloat { abs(ctm.a) }

    func clip() { clip(using: .winding) }

    func transparencyLayer(_ draw: () -> Void) {
        beginTransparencyLayer(auxiliaryInfo: nil)
        draw()
        endTransparencyLayer()
    }
}
#endif

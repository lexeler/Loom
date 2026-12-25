#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry

final class LoomBitmapContext: LoomDrawingContext {
    private struct State {
        var transform = CGAffineTransform.identity
        var color = LoomColor(red: 0, green: 0, blue: 0, alpha: 1)
        var area: CGRect
        var mask: [Float]?
        var antialiases = true
        var quality = LoomPictureDrawing.Quality.automatic
        var blend = LoomPictureDrawing.Blend.normal
    }

    private typealias Outline = (shape: LoomShapeCoverage.Shape, transform: CGAffineTransform)

    private var picture: LoomSoftwarePicture
    private var state: State
    private var saved: [State] = []
    private var layers: [(under: LoomSoftwarePicture, state: State, saved: Int)] = []
    private var path: [Outline] = []
    private var allowsAntialiasing = true
    private var isWhole = true

    init?(width: Int, height: Int) {
        guard width > 0, height > 0, let picture = Self.blank(width, height) else { return nil }
        self.picture = picture
        state = State(area: CGRect(x: 0, y: 0, width: width, height: height))
    }

    private static func blank(_ width: Int, _ height: Int) -> LoomSoftwarePicture? {
        LoomSoftwarePicture(LoomPictureDrawing(size: CGSize(width: width, height: height)), packedRows: LoomPixelImage.packsBGRARows, grid: { _ in nil })
    }

    private var flip: CGAffineTransform { CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(picture.height)) }
    private var device: CGAffineTransform { state.transform.concatenating(flip) }
    private var isCrisp: Bool { !(allowsAntialiasing && state.antialiases) }

    var boundingBoxOfClipPath: CGRect {
        state.area.isNull ? .null : state.area.applying(device.inverted())
    }

    var ctm: CGAffineTransform { state.transform }

    var interpolationQuality: LoomPictureDrawing.Quality {
        get { state.quality }
        set { state.quality = newValue }
    }

    func saveGState() { saved.append(state) }
    func restoreGState() { if let last = saved.popLast() { state = last } }
    func translateBy(x: CGFloat, y: CGFloat) { state.transform = state.transform.translatedBy(x: x, y: y) }
    func scaleBy(x: CGFloat, y: CGFloat) { state.transform = state.transform.scaledBy(x: x, y: y) }
    func concatenate(_ transform: CGAffineTransform) { state.transform = transform.concatenating(state.transform) }
    func setFillColor(_ color: LoomColor) { state.color = color }
    func setBlendMode(_ mode: LoomPictureDrawing.Blend) { state.blend = mode }
    func setAllowsAntialiasing(_ allows: Bool) { allowsAntialiasing = allows }
    func setShouldAntialias(_ antialiases: Bool) { state.antialiases = antialiases }
    func setAllowsFontSmoothing(_ allows: Bool) {}
    func setShouldSmoothFonts(_ smooths: Bool) {}
    func addRect(_ rect: CGRect) { path.append((.rect(rect), device)) }
    func addRects(_ rects: [CGRect]) { rects.forEach(addRect) }
    func addPath(_ path: CGPath) { self.path.append((.path(LoomPathArea(path.mapped { [device] in $0.applying(device) })), .identity)) }

    func clip(to rect: CGRect) { clip([(.rect(rect), device)], snaps: isCrisp) }
    func clip(to rect: CGRect, cornerRadius: CGFloat) { clip([(cornerRadius > 0 ? .roundedRect(rect, cornerRadius) : .rect(rect), device)], snaps: isCrisp) }
    func clip(to rects: [CGRect]) { clip(rects.map { (.rect($0), device) }) }

    func clip(using rule: LoomPathFillRule) {
        for case let (.path(area), _) in path { area.evenOdd = rule == .evenOdd }
        clip(path, evenOdd: rule == .evenOdd, snaps: isCrisp)
    }

    func beginTransparencyLayer(auxiliaryInfo: Never?) {
        layers.append((picture, state, saved.count))
        if let layer = Self.blank(picture.width, picture.height) { picture = layer } else { isWhole = false }
        (state.mask, state.blend) = (nil, .normal)
    }

    func endTransparencyLayer() {
        guard let layer = layers.popLast() else { return }
        let drawn = picture.grid.image
        (picture, state) = (layer.under, layer.state)
        saved.removeLast(max(0, saved.count - layer.saved))
        guard let drawn else { return isWhole = false }
        paint(.image(drawn, CGRect(x: 0, y: 0, width: picture.width, height: picture.height), .none), flip)
    }

    func fill(_ rect: CGRect) {
        path = []
        paint(.fill(state.color, rect), device)
    }

    func clear(_ rect: CGRect) { paint(.clear(rect), device) }
    func draw(_ image: LoomPixelImage, in rect: CGRect) { paint(.image(image, rect, state.quality), device) }

    func draw(_ text: LoomHostTextLayout?, at origin: CGPoint, color: LoomColor = .black, in area: CGRect? = nil) {
        let device = device, scale = device.a, point = origin.applying(device), page = CGRect(x: 0, y: 0, width: picture.width, height: picture.height)
        let box = area.map { $0.applying(device).integral.intersection(page) } ?? page
        guard !box.isEmpty else { return }
        guard let text, scale > 0, device.d == scale, device.b == 0, device.c == 0,
              let image = (LoomPictureBackends.current as? LoomTextPictureBackend)?.image(
                  of: [LoomPlacedText(layout: text, origin: CGPoint(x: (point.x - box.minX) / scale, y: (point.y - box.minY) / scale), color: color)],
                  width: Int(box.width), height: Int(box.height), scale: scale)
        else { return isWhole = false }
        paint(.image(image, CGRect(x: box.minX, y: page.height - box.maxY, width: box.width, height: box.height), .none), flip)
    }

    func draw(_ ink: LoomContextInk, dirtyRect: CGRect) -> Bool {
        let device = device, scale = abs(device.a * device.d - device.b * device.c).squareRoot()
        guard let picture = ink.picture(in: dirtyRect.intersection(boundingBoxOfClipPath), scale: scale) else { return false }
        let upright = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: picture.frame.minY + picture.frame.maxY)
        paint(.image(picture.image, picture.frame, .automatic), upright.concatenating(device))
        return true
    }

    private func paint(_ content: LoomPictureDrawing.Content, _ transform: CGAffineTransform) {
        guard state.area.width > 0, state.area.height > 0 else { return }
        let box = state.area.integral
        picture.paint(content, blend: state.blend, transform: transform, clip: .init(columns: Int(box.minX) ..< Int(box.maxX), rows: Int(box.minY) ..< Int(box.maxY), mask: state.mask, isCrisp: isCrisp)) { LoomPixelGrid($0) }
    }

    func makeImage() -> LoomPixelImage? { isWhole ? picture.grid.image : nil }

    private func clip(_ shapes: [Outline], evenOdd: Bool = false, snaps: Bool = false) {
        path = []
        let shapes = shapes.filter { !$0.shape.bounds.isNull }
        guard !shapes.isEmpty else { return }
        let frame = shapes.reduce(CGRect.null) { $0.union($1.shape.bounds.applying($1.transform)) }, first = shapes[0].transform
        state.area = state.area.intersection(snaps ? frame.integral : frame)
        guard state.area.width > 0, state.area.height > 0 else { return state.mask = nil }
        if shapes.count == 1, case .rect = shapes[0].shape, first.b == 0 && first.c == 0 || first.a == 0 && first.d == 0, state.area == state.area.integral { return }
        var mask = LoomShapeCoverage.joined(shapes.compactMap { LoomShapeCoverage($0.shape, transform: $0.transform) }, evenOdd: evenOdd, width: picture.width, height: picture.height)
        if isCrisp { mask = mask.map(LoomSoftwarePicture.Clip.crisp) }
        state.mask = state.mask.map { zip($0, mask).map { $0 * $1 } } ?? mask
    }
}
#endif

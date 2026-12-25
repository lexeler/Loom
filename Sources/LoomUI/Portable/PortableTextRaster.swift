#if LOOM_PORTABLE
import Foundation
import LoomCore

public struct LoomPlacedText {
    public let layout: LoomHostTextLayout
    public let origin: CGPoint
    public var color = LoomColor.black
}

public protocol LoomTextPictureBackend: LoomPictureBackend {
    func image(of texts: [LoomPlacedText], width: Int, height: Int, scale: CGFloat) -> LoomPixelImage?
}

final class LoomTextCanvas {
    private static let key = "LoomTextCanvas"
    private(set) var texts: [LoomPlacedText]? = []
    private let height: CGFloat?

    init(height: CGFloat?) { self.height = height }

    static var current: LoomTextCanvas? { Thread.current.threadDictionary[key] as? LoomTextCanvas }

    func record(_ draw: () -> Void) {
        let outer = Self.current
        Thread.current.threadDictionary[Self.key] = self
        defer { Thread.current.threadDictionary[Self.key] = outer }
        draw()
    }

    func add(_ layout: LoomHostTextLayout?, size: CGSize, at point: CGPoint) {
        guard let layout else { return texts = nil }
        texts?.append(LoomPlacedText(layout: layout, origin: CGPoint(x: point.x, y: height.map { $0 - point.y - size.height } ?? point.y)))
    }
}

extension LoomCoreTextBackend.Label {
    private static let unpainted: [NSAttributedString.Key] = [LoomTypesetter.spacerKey, .baselineOffset, .backgroundColor]

    var paints: Bool {
        var paints = true
        storage.enumerateAttributes(in: NSRange(location: 0, length: length)) { fields, _, _ in
            if Self.unpainted.contains(where: { fields[$0] != nil }) || [.underlineStyle, .strikethroughStyle].contains(where: { fields[$0] as? Int ?? 0 > 1 }) { paints = false }
        }
        return paints
    }

    func ink(scale: CGFloat) -> CGRect {
        let line = line
        #if canImport(CoreText)
        return line.imageBounds
        #else
        guard let font = line.glyphs.first?.style.font, line.glyphs.allSatisfy({ $0.style.font === font }),
              let mask = LoomTextShapers.current.mask(of: storage.string, font: font, scale: scale, x: 0) else {
            return CGRect(x: 0, y: -line.metrics.descent, width: line.metrics.inkWidth, height: line.metrics.ascent + line.metrics.descent)
        }
        return CGRect(x: CGFloat(mask.x) / scale, y: -CGFloat(mask.y + mask.height) / scale, width: CGFloat(mask.width) / scale, height: CGFloat(mask.height) / scale)
        #endif
    }

    func centeredPicture(size: CGSize, scale: CGFloat) -> LoomPixelImage? {
        guard length > 0, paints, let layout = layout(width: .greatestFiniteMagnitude), let start = layout.origins.first,
              let plan = LoomRasterPlan(CGRect(origin: .zero, size: size), scale: scale, flipped: false) else { return nil }
        let ink = ink(scale: scale)
        let pen = CGPoint(x: floorToScreenPixels(scale, size.width / 2 - ink.midX), y: floorToScreenPixels(scale, size.height / 2 - ink.midY))
        let origin = CGPoint(x: pen.x - start.x, y: CGFloat(plan.height) / scale - pen.y - start.y)
        if let backend = LoomPictureBackends.current as? LoomContextPictureBackend {
            return backend.image(of: layout, in: CGRect(x: -origin.x, y: -origin.y, width: CGFloat(plan.width) / scale, height: CGFloat(plan.height) / scale), scale: scale)
        }
        return (LoomPictureBackends.current as? LoomTextPictureBackend)?.image(of: [LoomPlacedText(layout: layout, origin: origin)], width: plan.width, height: plan.height, scale: scale)
    }

    public func draw(at point: CGPoint) {
        guard length > 0, let canvas = LoomTextCanvas.current else { return }
        canvas.add(paints ? layout(width: .greatestFiniteMagnitude) : nil, size: size, at: point)
    }
}

public extension LoomRaster {
    static func text(size: CGSize, scale: CGFloat, space: LoomColorSpace? = nil, flipped: Bool = true, draw: () -> Void) -> LoomPixelImage? {
        let rect = CGRect(origin: .zero, size: size)
        guard let plan = LoomRasterPlan(rect, scale: scale, flipped: flipped) else { return nil }
        let canvas = LoomTextCanvas(height: flipped ? nil : CGFloat(plan.height) / scale)
        canvas.record(draw)
        guard let texts = canvas.texts else { return nil }
        guard !texts.isEmpty else { return image(in: rect, scale: scale, flipped: flipped) { _ in } }
        return (LoomPictureBackends.current as? LoomTextPictureBackend)?.image(of: texts, width: plan.width, height: plan.height, scale: scale)
    }
}
#endif

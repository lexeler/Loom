#if (DEBUG || LOOM_BENCH) && os(macOS)
import Foundation
import LoomCore

final class GPUIFlatScene: GPUIDrawing {
    indirect enum Part {
        case quad(GPUIQuad)
        case image(LoomPixelImage, CGRect, source: CGRect, radius: Float, opacity: Float)
        case text(GPUIText, CGRect)
        case group(Float, [Part])

        func fits(in bounds: CGRect) -> Bool {
            switch self {
            case let .quad(quad): return bounds.contains(quad.rect)
            case let .image(_, rect, _, _, _), let .text(_, rect): return bounds.contains(rect)
            case let .group(_, parts): return parts.allSatisfy { $0.fits(in: bounds) }
            }
        }
    }

    static var enabled = GPUIText.enabled && ProcessInfo.processInfo.environment["LOOM_GPUI_SCENE"] != "0"
    private(set) static var made = 0
    private(set) static var pictures = 0

    let size: CGSize
    let parts: [Part]
    let needsClip: Bool
    private let ops: [DrawOp]
    private let scale: CGFloat
    private let space: LoomColorSpace
    private(set) lazy var picture: LoomPixelImage? = Flattener.draw(ops, size: size, scale: scale, space: space)

    init(_ ops: [DrawOp], size: CGSize, scale: CGFloat, space: LoomColorSpace) {
        self.ops = ops
        self.size = size
        self.scale = scale
        self.space = space
        parts = Self.parts(ops, scale: scale, space: space)
        let bounds = CGRect(origin: .zero, size: size)
        needsClip = !parts.allSatisfy { $0.fits(in: bounds) }
        Self.made += 1
    }

    func natural(contentsScale: CGFloat) -> CGSize { size }

    private static func parts(_ ops: [DrawOp], scale: CGFloat, space: LoomColorSpace) -> [Part] {
        var parts: [Part] = []
        parts.reserveCapacity(ops.count)
        for op in ops {
            if case let .translucent(_, opacity, inner) = op {
                if LoomGPUIFlatScenePlan.shouldIncludeGroup(opacity: Double(opacity)) { parts.append(.group(Float(opacity), Self.parts(inner, scale: scale, space: space))) }
            } else if let part = native(op, scale: scale, space: space) ?? drawn(op, scale: scale, space: space) {
                parts.append(part)
            }
        }
        return parts
    }

    private static func native(_ op: DrawOp, scale: CGFloat, space: LoomColorSpace) -> Part? {
        switch op {
        case let .fill(rect, color, radius, ellipse):
            guard LoomGPUIFlatScenePlan.canDrawFill(ellipse: ellipse, width: rect.width, height: rect.height) else { return nil }
            let clamped = LoomGPUIFlatScenePlan.clampedRadius(requested: radius, width: rect.width, height: rect.height, ellipse: ellipse)
            return .quad(GPUIQuad(rect: rect, radii: GPUIRadii(all: clamped), fill: GPUIColor.packed(color)))
        case let .drawnFill(rect, color, corners):
            guard !corners.masked else { return nil }
            let limit = min(rect.width, rect.height) / 2
            func radius(_ value: CGFloat) -> Float { Float(max(0, min(value, limit))) }
            let radii = GPUIRadii(topLeft: radius(corners.topLeading), topRight: radius(corners.topTrailing), bottomRight: radius(corners.bottomTrailing), bottomLeft: radius(corners.bottomLeading))
            if !radii.isZero, LoomGPUIFlatScenePlan.canCacheDrawnFill(rect, scale: scale),
               let cached = drawn(op, scale: scale, space: space) { return cached }
            return .quad(GPUIQuad(rect: rect, radii: radii, fill: GPUIColor.packed(color)))
        case let .stroke(rect, color, width, radius):
            let clamped = LoomGPUIFlatScenePlan.strokeRadius(requested: radius, width: rect.width, height: rect.height, strokeWidth: width)
            return .quad(GPUIQuad(rect: rect, radii: GPUIRadii(all: clamped), borderWidth: Float(width), border: GPUIColor.packed(color)))
        case let .text(rect, box, color, inset, align):
            return GPUIText.make(box, color: color, in: rect, inset: inset, align: align, scale: scale, space: space).map { .text($0.text, $0.rect) }
        case let .image(rect, image, mode, density, opacity, radius):
            return Self.image(image, in: rect, mode: mode, density: density, opacity: opacity, radius: radius)
        case let .vector(rect, vector, _, current, tint):
            guard isWhole(rect, scale: scale), let image = LoomVectorRender.raster(vector, size: rect.size, scale: scale, current: current, tint: tint) else { return nil }
            return .image(image, rect, source: CGRect(x: 0, y: 0, width: 1, height: 1), radius: 0, opacity: 1)
        case .translucent:
            return nil
        }
    }

    private static func isWhole(_ rect: CGRect, scale: CGFloat) -> Bool {
        LoomGPUIFlatScenePlan.isWhole(minX: rect.minX, minY: rect.minY, width: rect.width, height: rect.height, scale: scale)
    }

    private static func image(_ image: LoomPixelImage, in rect: CGRect, mode: String, density: CGFloat, opacity: CGFloat, radius: CGFloat) -> Part? {
        let pixels = image.pixelSize
        guard pixels.width > 0, pixels.height > 0 else { return nil }
        let natural = CGSize(width: pixels.width / density, height: pixels.height / density)
        guard let placement = LoomImageTransform.placement(natural, in: rect, mode: mode, radius: radius) else { return nil }
        return .image(image, placement.target, source: placement.source, radius: Float(radius), opacity: Float(opacity))
    }

    private static func drawn(_ op: DrawOp, scale: CGFloat, space: LoomColorSpace) -> Part? {
        guard !op.rect.isEmpty else { return nil }
        let aligned = LoomGPUIFlatScenePlan.alignedDrawBounds(minX: op.rect.minX, minY: op.rect.minY, maxX: op.rect.maxX, maxY: op.rect.maxY, scale: scale)
        let left = aligned.left, top = aligned.top
        let size = CGSize(width: aligned.width, height: aligned.height)
        let local = [op.offsetBy(dx: -left, dy: -top)]
        let image = FlatImageKey(local, size: size, scale: scale, space: space).map { $0.image(local, size: size, scale: scale) } ?? Flattener.draw(local, size: size, scale: scale, space: space)
        guard let image else { return nil }
        pictures += 1
        let pixels = image.pixelSize
        let rect = CGRect(x: left, y: top, width: pixels.width / scale, height: pixels.height / scale)
        return .image(image, rect, source: CGRect(x: 0, y: 0, width: 1, height: 1), radius: 0, opacity: 1)
    }
}
#endif

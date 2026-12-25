#if LOOM_PORTABLE
@_exported import class LoomCore.LoomIconCatalog
import Foundation
import LoomCore
import LoomGeometry

public struct LoomImage: Hashable {
    private enum Content {
        case empty
        case pixels(LoomPixelImage)
        case vector(LoomVector, LoomVectorTable.Scaling)
        case encoded(Data)
        case symbol(String, size: CGFloat, LoomFontWeight)
    }

    private final class Picture {
        let content: Content
        let size: CGSize

        init(_ content: Content, size: CGSize) {
            self.content = content
            self.size = size
        }
    }

    private let picture: Picture

    private init(_ picture: Picture) { self.picture = picture }

    public init(_ image: LoomPixelImage, size: CGSize) { self.init(Picture(.pixels(image), size: size)) }
    public init(_ image: LoomPixelImage) { self.init(image, size: image.systemSize) }
    public init(size: CGSize) { self.init(Picture(.empty, size: size)) }

    public init?(vector: LoomVector, scaling: LoomVectorTable.Scaling = .vector) {
        guard LoomIconImagePlan.acceptsVectorSize(vector.size) else { return nil }
        self.init(Picture(.vector(vector, scaling), size: vector.size))
    }

    public init?(data: Data) {
        guard let image = LoomPictureBackends.current?.image(from: data, size: nil, scale: 1) else { return nil }
        self.init(Picture(.encoded(data), size: image.pixelSize))
    }

    public init?(named name: String, in bundle: Bundle? = nil) {
        guard let image = LoomPictureBackends.current?.image(named: name) else { return nil }
        self.init(image)
    }

    public init?(symbol name: String, size: CGFloat, weight: LoomFontWeight) {
        guard let image = LoomPictureBackends.current?.image(of: LoomSymbolPicture(name: name, size: size, weight: weight, scale: 1)) else { return nil }
        self.init(Picture(.symbol(name, size: size, weight), size: image.size))
    }

    public var size: CGSize { picture.size }
    public var pattern: LoomColor { .clear }
    public var identity: AnyObject { picture }
    public var cgImage: LoomPixelImage? { cgImage(scale: 1) }

    public var vector: LoomVector? {
        guard case let .vector(vector, _) = picture.content else { return nil }
        return vector
    }

    public func cgImage(scale: CGFloat, size: CGSize? = nil) -> LoomPixelImage? { image(scale: scale, size: size, tint: nil) }

    public func image(scale: CGFloat, size: CGSize? = nil, tint: LoomColor?) -> LoomPixelImage? {
        switch picture.content {
        case .empty: return nil
        case let .pixels(image):
            return tint.map { LoomImageTransform.tinted(image, color: $0, space: deviceColorSpace) } ?? image
        case let .encoded(data):
            let image = LoomPictureBackends.current?.image(from: data, size: size ?? picture.size, scale: scale)
            return image.flatMap { image in tint.map { LoomImageTransform.tinted(image, color: $0, space: deviceColorSpace) } ?? image }
        case let .symbol(name, points, weight):
            let shown = size ?? picture.size, zoom = max(shown.width / picture.size.width, shown.height / picture.size.height)
            return LoomPictureBackends.current?.image(of: LoomSymbolPicture(name: name, size: points, weight: weight, scale: scale * zoom))?.image(scale: 1, tint: tint)
        case let .vector(vector, _):
            return LoomPictureBackends.current?.image(of: LoomVectorPicture(vector: vector, size: size ?? picture.size, scale: scale, tint: tint))
        }
    }

    public func precomposed(_ color: LoomColor? = nil, flipVertical: Bool = false, flipHorizontal: Bool = false, scale: CGFloat = System.backingScale, zoom: CGFloat = 1) -> LoomPixelImage {
        let scale = scale.isZero ? System.backingScale : scale
        var drawing = LoomPictureDrawing(size: CGSize(width: size.width * zoom, height: size.height * zoom), scale: scale, space: deviceColorSpace)
        drawing.mirror(horizontally: flipHorizontal, vertically: flipVertical)
        if let image = image(scale: scale, size: drawing.size, tint: nil) {
            if let color {
                drawing.clip(to: drawing.bounds, mask: image, quality: .high)
                drawing.fill(drawing.bounds, color)
            } else {
                drawing.draw(image, in: drawing.bounds, quality: .high)
            }
        }
        return drawing.pixelsOrBlank()
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.picture === rhs.picture }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(picture)) }

    public struct Weak {
        private weak var picture: Picture?
        public init(_ image: LoomImage) { picture = image.picture }
        public var image: LoomImage? { picture.map { LoomImage($0) } }
    }
}

private struct VectorImageFactory: LoomIconImageFactory {
    func makeIconImage(_ vector: LoomVector) -> LoomImage? { LoomImage(vector: vector) }
}

public final class LoomIconSet: LoomIconCatalog {
    public struct FormatError: Error, CustomStringConvertible {
        public let description: String
    }

    private let images: LoomIconSetImages<VectorImageFactory>

    public override init(table: LoomVectorTable) {
        images = LoomIconSetImages(table: table, factory: VectorImageFactory())
        super.init(table: table)
    }

    public convenience init(bytes: [UInt8]) throws {
        self.init(table: try Self.read(bytes, limitError: FormatError.init))
    }

    public func image(named name: String) -> LoomImage? { images.image(named: name) }
    public var cachedImages: Int { images.cachedImages }
}
#endif

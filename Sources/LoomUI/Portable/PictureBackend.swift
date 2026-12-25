import Foundation
import LoomCore

public struct LoomVectorPicture {
    public let vector: LoomVector
    public let size: CGSize
    public let scale: CGFloat
    public let tint: LoomColor?

    public init(vector: LoomVector, size: CGSize, scale: CGFloat, tint: LoomColor? = nil) {
        self.vector = vector
        self.size = size
        self.scale = scale
        self.tint = tint
    }
}

public struct LoomSymbolPicture {
    public let name: String
    public let size: CGFloat
    public let weight: LoomFontWeight
    public let scale: CGFloat

    public init(name: String, size: CGFloat, weight: LoomFontWeight, scale: CGFloat) {
        self.name = name
        self.size = size
        self.weight = weight
        self.scale = scale
    }
}

public protocol LoomPictureBackend: AnyObject {
    func image(of picture: LoomVectorPicture) -> LoomPixelImage?
    func image(from data: Data, size: CGSize?, scale: CGFloat) -> LoomPixelImage?
    func image(named name: String) -> LoomPixelImage?
    func image(of symbol: LoomSymbolPicture) -> LoomImage?
}

public extension LoomPictureBackend {
    func image(from data: Data, size: CGSize?, scale: CGFloat) -> LoomPixelImage? { nil }
    func image(named name: String) -> LoomPixelImage? { nil }
    func image(of symbol: LoomSymbolPicture) -> LoomImage? { nil }
}

public enum LoomPictureBackends {
    private static let lock = NSLock()
    private static var installed: LoomPictureBackend?

    public static var current: LoomPictureBackend? {
        get { lock.withLock { installed } }
        set { lock.withLock { installed = newValue } }
    }
}

import Foundation
import LoomGeometry
#if canImport(CoreGraphics)

public typealias LoomColor = CGColor
public typealias LoomPixelImage = CGImage
public typealias LoomColorSpace = CGColorSpace

public extension LoomColor {
    static func attribute(_ value: Any?) -> LoomColor? {
        guard let value, CFGetTypeID(value as CFTypeRef) == typeID else { return nil }
        return (value as! LoomColor)
    }
}

package extension LoomPixelImage {
    static let packsBGRARows = true
}
#else
public final class LoomColor: LoomAttributeValue {
    public let red: CGFloat
    public let green: CGFloat
    public let blue: CGFloat
    public let alpha: CGFloat

    public init(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
        super.init()
    }

    public convenience init(gray: CGFloat, alpha: CGFloat) {
        let level = CGFloat(LoomGenericRGB.sRGB(gray: Double(gray)))
        self.init(red: level, green: level, blue: level, alpha: alpha)
    }

    public static let black = LoomColor(red: 0, green: 0, blue: 0)
    public static let white = LoomColor(red: 1, green: 1, blue: 1)
    public static let clear = LoomColor(red: 0, green: 0, blue: 0, alpha: 0)
    public static func attribute(_ value: Any?) -> LoomColor? { value as? LoomColor }

    public var numberOfComponents: Int { 4 }
    public var components: [CGFloat]? { [red, green, blue, alpha] }
    public func copy(alpha: CGFloat) -> LoomColor? { LoomColor(red: red, green: green, blue: blue, alpha: alpha) }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? LoomColor else { return false }
        return red == other.red && green == other.green && blue == other.blue && alpha == other.alpha
    }

    public override var hash: Int { [red, green, blue, alpha].hashValue }
}

public final class LoomColorSpace: Hashable {
    public static let sRGB = "kCGColorSpaceSRGB"
    public let name: String

    public init?(name: String) { self.name = name }

    public static func == (lhs: LoomColorSpace, rhs: LoomColorSpace) -> Bool { lhs.name == rhs.name }

    public func hash(into hasher: inout Hasher) { hasher.combine(name) }
}

public final class LoomPixelImage: Equatable {
    public static func == (a: LoomPixelImage, b: LoomPixelImage) -> Bool { a === b }

    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let pixels: [UInt8]

    public init?(width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8]) {
        guard width > 0, height > 0, bytesPerRow / 4 >= width, pixels.count / bytesPerRow >= height else { return nil }
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.pixels = pixels
    }

    package static let packsBGRARows = false

    package static func bgra(width: Int, height: Int, bytesPerRow: Int, pixels: [UInt8], space: LoomColorSpace) -> LoomPixelImage? {
        LoomPixelImage(width: width, height: height, bytesPerRow: bytesPerRow, pixels: pixels)
    }

    package func bgraPixels(space: LoomColorSpace) -> (bytesPerRow: Int, pixels: [UInt8])? {
        (bytesPerRow, pixels)
    }

    public func cropping(to rect: CGRect) -> LoomPixelImage? {
        guard !rect.isNull, rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite else { return nil }
        let left = Int(max(0, min(CGFloat(width), rect.minX.rounded(.down)))), right = Int(max(0, min(CGFloat(width), rect.maxX.rounded(.up))))
        let top = Int(max(0, min(CGFloat(height), rect.minY.rounded(.down)))), bottom = Int(max(0, min(CGFloat(height), rect.maxY.rounded(.up))))
        guard right > left, bottom > top else { return nil }
        var cropped: [UInt8] = []
        cropped.reserveCapacity((right - left) * (bottom - top) * 4)
        for row in top ..< bottom { cropped.append(contentsOf: pixels[row * bytesPerRow + left * 4 ..< row * bytesPerRow + right * 4]) }
        return LoomPixelImage(width: right - left, height: bottom - top, bytesPerRow: (right - left) * 4, pixels: cropped)
    }
}
#endif

public extension LoomPixelImage {
    var pixelSize: CGSize { CGSize(width: CGFloat(width), height: CGFloat(height)) }
    func pointSize(scale: CGFloat) -> CGSize {
        let divisor = scale > 0 ? scale : 1
        return CGSize(width: CGFloat(width) / divisor, height: CGFloat(height) / divisor)
    }
}

package extension LoomPixelImage {
    var rasterByteCount: Int { bytesPerRow * height }
}

extension LoomColor {
    #if canImport(AppKit) || !canImport(CoreGraphics)
    static var fallbackInk: LoomColor { .black }
    #else
    static let fallbackInk = LoomColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
    #endif
}

public extension LoomColor {
    package static func loomRGB(_ hex: UInt32, _ alpha: CGFloat = 1) -> LoomColor {
        loomSRGB(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: alpha)
    }

    static func loomSRGB(red: CGFloat, green: CGFloat, blue: CGFloat, alpha: CGFloat) -> LoomColor {
        #if canImport(CoreGraphics)
        if #available(macOS 10.15, *) { return LoomColor(srgbRed: red, green: green, blue: blue, alpha: alpha) }
        if let space = LoomColorSpace(name: LoomColorSpace.sRGB), let color = LoomColor(colorSpace: space, components: [red, green, blue, alpha]) {
            return color
        }
        #endif
        return LoomColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    package static func loomSRGB(_ c: SIMD4<Double>) -> LoomColor {
        loomSRGB(red: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: CGFloat(c.w))
    }
}

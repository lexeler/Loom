import Foundation

enum LoomElementPicturePlan {
    static func fits(_ size: CGSize, scale: CGFloat) -> Bool {
        let width = size.width * scale, height = size.height * scale
        return scale.isFinite && scale > 0 && width.isFinite && height.isFinite && width > 0 && height > 0 && width <= 8192 && height <= 8192 && width * height <= 16_777_216
    }
}

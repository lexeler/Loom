import Foundation

public enum LoomInlineMediaFrame {
    public static func rect(from left: CGFloat, to right: CGFloat, ascent: CGFloat, descent: CGFloat) -> CGRect {
        let left = floor(left), width = floor(ceil(right) - left)
        return CGRect(x: left + 1, y: floor(-ascent), width: width + width.truncatingRemainder(dividingBy: 2), height: ceil(ascent + descent)).insetBy(dx: -2, dy: -2)
    }
}

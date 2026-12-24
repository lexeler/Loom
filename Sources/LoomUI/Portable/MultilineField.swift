import Foundation
import LoomCore

enum LoomMultilineField {
    static let minimumHeight: CGFloat = 28
    static let horizontalInset: CGFloat = 8
    static let verticalInset: CGFloat = 6
    static let textPadding: CGFloat = 2

    static func applies(_ e: Element) -> Bool {
        e.kind == .textField && e.style.lineLimit >= 2 && !e.style.secure
    }

    static func size(_ e: Element, font: LoomFont, maxWidth: CGFloat) -> CGSize {
        let width = maxWidth.isFinite ? maxWidth : 200
        let textWidth = width - 2 * horizontalInset - 2 * textPadding
        let count = lines(e.style.text, font: font, width: textWidth, limit: e.style.lineLimit)
        let height = max(minimumHeight, ceil(CGFloat(count) * lineHeight(font)) + 2 * verticalInset)
        return CGSize(width: width, height: height)
    }

    static func frame(in rect: CGRect) -> CGRect {
        CGRect(x: rect.minX + horizontalInset, y: rect.minY + verticalInset - 1, width: max(0, rect.width - 2 * horizontalInset), height: max(0, rect.height - 2 * verticalInset + 2))
    }
}

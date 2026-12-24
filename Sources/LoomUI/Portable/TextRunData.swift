import Foundation
import LoomCore

public final class TextViewFormattedDateData: LoomAttributeValue {
    public let fullDate: String
    public let menuPick: ((String) -> Void)?

    public init(text _: String, date _: Int32, isRelative _: Bool = false, fullDate: String = "", menuPick: ((String) -> Void)? = nil) {
        self.fullDate = fullDate
        self.menuPick = menuPick
        super.init()
    }
}

public final class TextViewBlockQuoteData: LoomAttributeValue {
    public let id: Int
    public let colors: LoomQuoteColors
    public let space: CGFloat
    public let isCode: Bool
    public let header: LoomCoreTextBackend.LabelLayout?
    public let collapsable: Bool

    public init(id: Int, colors: LoomQuoteColors, isCode: Bool = false, space: CGFloat = 4, header: LoomCoreTextBackend.LabelLayout? = nil, collapsable: Bool = false) {
        self.id = id
        self.colors = colors
        self.isCode = isCode
        self.space = space
        self.header = header
        self.collapsable = collapsable
        super.init()
    }

    override public func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? TextViewBlockQuoteData else { return false }
        return id == other.id && colors == other.colors && isCode == other.isCode
            && space == other.space && collapsable == other.collapsable && header === other.header
    }

    public override var hash: Int {
        var hasher = Hasher()
        hasher.combine(id)
        hasher.combine(colors.main)
        hasher.combine(colors.secondary)
        hasher.combine(colors.tertiary)
        hasher.combine(space)
        hasher.combine(isCode)
        hasher.combine(collapsable)
        if let header {
            hasher.combine(ObjectIdentifier(header))
        }
        return hasher.finalize()
    }
}

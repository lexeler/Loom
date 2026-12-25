import Foundation

public struct LoomSwipeOptionFields: Equatable, LoomSwipeOptionItem {
    public let id: String
    public let title: String
    public let icon: String
    public let color: ColorRef?
    public let iconColor: ColorRef?
    public let textColor: ColorRef?
    public let destructive: Bool
    public let fill: Bool
    public let closeOnUpdate: Bool
    public let animationGroup: String?

    public init?(_ value: Value) {
        guard case let .record(fields) = value else { return nil }
        id = fields["id"]?.text ?? ""
        title = fields["title"]?.text ?? id
        icon = fields["icon"]?.asString ?? ""
        color = fields["color"].flatMap { ColorRef($0) }
        iconColor = fields["iconColor"].flatMap { ColorRef($0) }
        textColor = fields["textColor"].flatMap { ColorRef($0) }
        destructive = fields["destructive"]?.isTruthy ?? false
        fill = fields["fill"]?.isTruthy ?? false
        closeOnUpdate = fields["closeOnUpdate"]?.isTruthy ?? false
        animationGroup = fields["animationGroup"]?.asString
    }

    public var group: String { animationGroup ?? id }

    public static func list(_ value: Value?) -> [LoomSwipeOptionFields] {
        (value?.asList ?? []).compactMap { LoomSwipeOptionFields($0) }
    }
}

public struct LoomSwipeOptionLists: Equatable {
    public let leading: Value
    public let trailing: Value

    public init(_ fields: LoomRecord) {
        leading = fields["leading"] ?? .null
        trailing = fields["trailing"] ?? .null
    }

    public func options(direction: CGFloat, rightToLeft: Bool) -> [LoomSwipeOptionFields] {
        let options = LoomSwipeOptionFields.list(Self.isLeading(direction, rightToLeft: rightToLeft) ? leading : trailing)
        return rightToLeft ? options.reversed() : options
    }

    static func isLeading(_ direction: CGFloat, rightToLeft: Bool) -> Bool { (direction > 0) != rightToLeft }

    public static func drags(_ fields: LoomRecord) -> Bool { fields["drag"]?.isTruthy == true }

    public static func allowsDrag(_ fields: LoomRecord, direction: CGFloat, rightToLeft: Bool) -> Bool {
        fields[isLeading(direction, rightToLeft: rightToLeft) ? "leading" : "trailing"]?.isTruthy == true
    }

    public static func isOffered(_ fields: LoomRecord) -> Bool {
        if drags(fields) { return fields["leading"]?.isTruthy == true || fields["trailing"]?.isTruthy == true }
        return fields["leading"]?.asList?.isEmpty == false || fields["trailing"]?.asList?.isEmpty == false
    }

    public static func edgeClaims(_ fields: LoomRecord, _ place: () -> (x: CGFloat, width: CGFloat)) -> Bool {
        guard let edge = fields["edge"]?.asDouble, edge > 0 else { return true }
        let (x, width) = place()
        return x <= CGFloat(edge) || x >= width - CGFloat(edge)
    }
}

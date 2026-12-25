import Foundation

public enum LoomScrollIndicator {
    public struct Style: Equatable {
        public var width: CGFloat
        public var radius: CGFloat
        public var inset: CGFloat
        public var day: LoomColor?
        public var night: LoomColor?
        public var top: CGFloat?
        public var bottom: CGFloat?
        public var hoverWidth: CGFloat?
        public var hold: TimeInterval?
        public var fade: TimeInterval?

        public init(width: CGFloat, radius: CGFloat, inset: CGFloat, day: LoomColor?, night: LoomColor?,
                    top: CGFloat? = nil, bottom: CGFloat? = nil, hoverWidth: CGFloat? = nil, hold: TimeInterval? = nil, fade: TimeInterval? = nil) {
            self.width = width
            self.radius = radius
            self.inset = inset
            self.day = day
            self.night = night
            self.top = top
            self.bottom = bottom
            self.hoverWidth = hoverWidth
            self.hold = hold
            self.fade = fade
        }
    }

    public static var style: Style?

    public static func trackInsets(scroller: (top: CGFloat, bottom: CGFloat), chrome: (top: CGFloat, bottom: CGFloat), style: Style?) -> (top: CGFloat, bottom: CGFloat) {
        (style?.top.map { max(scroller.top, chrome.top) + $0 } ?? scroller.top,
         style?.bottom.map { max(scroller.bottom, chrome.bottom) + $0 } ?? scroller.bottom)
    }

    public static func width(expanded: Bool, style: Style?) -> CGFloat {
        expanded ? style?.hoverWidth ?? max(LoomScroller.hoverWidth, style?.width ?? 0) : style?.width ?? LoomScroller.width
    }

    public static func inset(style: Style?) -> CGFloat { style?.inset ?? LoomScroller.inset }

    public static func radius(width: CGFloat, expanded: Bool, style: Style?) -> CGFloat {
        expanded ? width / 2 : min(style?.radius ?? width / 2, width / 2)
    }

    public static func color(dark: Bool, style: Style?) -> LoomColor? { dark ? style?.night : style?.day }
    public static func holdTime(style: Style?) -> TimeInterval { style?.hold ?? LoomScroller.hold }
    public static func fadeTime(style: Style?) -> TimeInterval { style?.fade ?? LoomScroller.fade }

    public static func strength(age: TimeInterval, style: Style?) -> Double {
        LoomScroller.strength(after: age, hold: holdTime(style: style), fade: fadeTime(style: style))
    }
}

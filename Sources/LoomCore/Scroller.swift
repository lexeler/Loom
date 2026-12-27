import Foundation
import LoomGeometry

public struct LoomScroller {
    public static let reach: CGFloat = 12
    public static let shortest: CGFloat = 24
    public static let squeezed: CGFloat = 8
    public static let width: CGFloat = 3
    public static let hoverWidth: CGFloat = 7
    public static let inset: CGFloat = 2
    public static let hold = 1.0
    public static let fade = 0.3

    private let start: CGFloat
    private let track: CGFloat
    private let visible: CGFloat
    private let content: CGFloat

    public init(start: CGFloat, track: CGFloat, visible: CGFloat, content: CGFloat) {
        self.start = start
        self.track = track
        self.visible = visible
        self.content = content
    }

    public var isNeeded: Bool { content > visible + 1 }

    private var end: CGFloat { content - visible }

    public static func strength(after age: Double) -> Double { strength(after: age, hold: hold, fade: fade) }

    public static func strength(after age: Double, hold: Double, fade: Double) -> Double {
        guard fade > 0 else { return age < hold ? 1 : 0 }
        return max(0, min(1, (hold + fade - age) / fade))
    }

    public func length(at offset: CGFloat) -> CGFloat {
        let full = min(track, max(Self.shortest, track * visible / content))
        let past = max(0, -offset, offset - end)
        return max(min(full, Self.squeezed), full - past)
    }

    public func position(at offset: CGFloat, length: CGFloat) -> CGFloat {
        start + (track - length) * min(1, max(0, offset / end))
    }

    public func offset(dragging point: CGFloat, grab: CGFloat, length: CGFloat) -> CGFloat {
        min(1, max(0, (point - start - length * grab) / max(1, track - length))) * end
    }
}

public enum LoomScrollerPress: Equatable {
    case holds(grab: CGFloat, moves: Bool)
    case pages(CGFloat)

    public init(at point: CGFloat, knob: CGFloat, length: CGFloat, jumps: Bool, page: CGFloat) {
        if point >= knob, point <= knob + length {
            self = .holds(grab: (point - knob) / length, moves: false)
        } else if jumps {
            self = .holds(grab: 0.5, moves: true)
        } else {
            self = .pages(point < knob ? -page : page)
        }
    }
}

public final class LoomScrollerHold {
    public static let pause = 0.4

    public private(set) weak var element: Element?
    public private(set) var grab: CGFloat?
    public var point = CGPoint.zero
    private var next: DispatchWorkItem? { willSet { next?.cancel() } }

    public init() {}
    deinit { next?.cancel() }

    public func take(_ e: Element?, grab: CGFloat? = nil) { (element, self.grab, next) = (e, grab, nil) }

    public func offset(on track: LoomScrollTrack?, at y: CGFloat, scale: CGFloat? = nil, pages: Bool = false) -> CGFloat? {
        guard let e = element, grab != nil || pages else { return nil }
        guard let track else { take(nil); return nil }
        let now = e.scrollOffset.y, knob = track.rect(at: now, expanded: false, scale: scale)
        let offset = grab.map { track.offset(at: y, grab: $0, from: now, scale: scale) }
            ?? e.clampedScrollOffset(y < knob.minY ? now - e.pageDistance : y > knob.maxY ? now + e.pageDistance : now)
        return abs(offset - now) > 0.01 ? offset : nil
    }

    public func stopsPaging() -> Bool {
        defer { next = nil }
        return next != nil
    }

    public func pagesOn(after delay: Double = 0.1, _ page: @escaping () -> Void) {
        guard element != nil, grab == nil else { return }
        let work = DispatchWorkItem(block: page)
        next = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

public struct LoomScrollTrack {
    public let width: CGFloat, top: CGFloat, length: CGFloat
    public let style: LoomScrollIndicator.Style?
    private let offset: CGFloat, scroller: LoomScroller, fixedWidths: (resting: CGFloat, expanded: CGFloat)?

    public init?(width: CGFloat, height: CGFloat, contentHeight: CGFloat, scrollerInsets: (top: CGFloat, bottom: CGFloat),
                 chromeInsets: (top: CGFloat, bottom: CGFloat), style: LoomScrollIndicator.Style?, margin: CGFloat = 0,
                 fixedWidths: (resting: CGFloat, expanded: CGFloat)? = nil, minimumTrack: CGFloat = 0, offset: CGFloat = 0) {
        (self.width, self.style, self.fixedWidths, self.offset) = (width, style, fixedWidths, offset)
        let insets: (top: CGFloat, bottom: CGFloat) = style != nil ? LoomScrollIndicator.trackInsets(scroller: scrollerInsets, chrome: chromeInsets, style: style) : (max(0, scrollerInsets.top), max(0, scrollerInsets.bottom))
        (top, length) = (insets.top, height - insets.top - insets.bottom)
        scroller = LoomScroller(start: top + margin, track: minimumTrack > 0 ? max(minimumTrack, length - margin * 2) : length - margin * 2, visible: height, content: contentHeight)
        guard (minimumTrack > 0 || length > margin * 2), scroller.isNeeded else { return nil }
    }
    public init?(_ element: Element, style: LoomScrollIndicator.Style?, margin: CGFloat = 0, fixedWidths: (CGFloat, CGFloat)? = nil) {
        self.init(width: element.frame.width, height: element.frame.height, contentHeight: element.contentSize.height,
                  scrollerInsets: element.shownScrollerInsets, chromeInsets: (element.contentInsetTop, element.contentInsetBottom),
                  style: style, margin: margin, fixedWidths: fixedWidths, offset: element.scrollOffset.y)
    }
    public var knob: CGRect { rect(expanded: false) }
    public func rect(at offset: CGFloat? = nil, expanded: Bool, scale: CGFloat? = nil) -> CGRect {
        let at = offset ?? self.offset, rawLength = scroller.length(at: at), height = scale.map { (rawLength * $0).rounded() / $0 } ?? rawLength
        let rawY = scroller.position(at: at, length: height), y = scale.map { (rawY * $0).rounded() / $0 } ?? rawY
        let w = fixedWidths.map { expanded ? $0.expanded : $0.resting } ?? LoomScrollIndicator.width(expanded: expanded, style: style)
        return CGRect(x: width - LoomScrollIndicator.inset(style: style) - w, y: y, width: w, height: height)
    }
    public func contains(_ point: CGPoint, at offset: CGFloat? = nil) -> Bool {
        let edge = width - LoomScroller.reach, left = style == nil ? edge : min(edge, rect(at: offset, expanded: false).minX, rect(at: offset, expanded: true).minX)
        return point.x >= left && point.x <= width && point.y >= top && point.y < top + length
    }
    public func offset(at y: CGFloat, grab: CGFloat, from offset: CGFloat? = nil, scale: CGFloat? = nil) -> CGFloat {
        scroller.offset(dragging: y, grab: grab, length: rect(at: offset, expanded: false, scale: scale).height)
    }
}

import Foundation
import LoomCore

final class LoomOverMediaMark {
    static let enabled = ProcessInfo.processInfo.environment["TG_LOOM_SCROLL_MEDIA_ORDER"] != "0"
    weak var element: Element?
    var suspended = false

    init(_ e: Element) {
        element = e
    }
}

struct LoomOverMediaMarks {
    private var marks: [ObjectIdentifier: LoomOverMediaMark] = [:]
    private var pruneCount = 256

    var isEmpty: Bool { marks.isEmpty }
    var elements: [Element] { marks.values.compactMap(\.element) }

    subscript(id: ObjectIdentifier) -> LoomOverMediaMark? { marks[id] }

    mutating func removeAll() { marks.removeAll() }

    mutating func markContent(over media: Element, raises: () -> Bool) {
        var rect = media.frame.offsetBy(dx: media.style.offsetX, dy: media.style.offsetY)
        var current = media
        var inScroll: Bool?
        var blocker = Self.outermostLiftBlocker(media)
        while let parent = current.parent, !Self.liftStops(parent) {
            let siblings = parent.children
            if siblings.count > 1, parent.kind != .fits, siblings.last !== current, let index = siblings.firstIndex(where: { $0 === current }) {
                var start = index + 1
                if blocker == nil {
                    for i in stride(from: siblings.count - 1, to: index, by: -1) where !siblings[i].style.hidden && Self.containsMedia(siblings[i]) {
                        start = i + 1
                        break
                    }
                }
                let kept = blocker == nil ? start : siblings.count
                if !marks.isEmpty, kept > index + 1 {
                    for s in siblings[(index + 1)..<kept] { unmark(s) }
                }
                if blocker == nil {
                    for s in siblings[start...] where !mark(s, over: rect, inScroll: &inScroll, raises: raises) { return }
                }
            }
            if !parent.kind.isTransparent {
                rect = rect.offsetBy(dx: parent.frame.minX + parent.style.offsetX, dy: parent.frame.minY + parent.style.offsetY)
            }
            if parent === blocker { blocker = nil }
            current = parent
        }
        if marks.count >= pruneCount {
            marks = marks.filter { $0.value.element != nil }
            pruneCount = max(256, marks.count * 2)
        }
    }

    private mutating func mark(_ s: Element, over rect: CGRect, inScroll: inout Bool?, raises: () -> Bool) -> Bool {
        let style = s.style
        guard !style.hidden, s.kind != .spacer else { return true }
        if s.kind.isTransparent, !s.isLazy {
            for c in s.children where !mark(c, over: rect, inScroll: &inScroll, raises: raises) { return false }
            return true
        }
        let frame = s.frame.offsetBy(dx: style.offsetX, dy: style.offsetY)
        guard frame.width > 0, frame.height > 0, frame.intersects(rect) else { return true }
        let id = ObjectIdentifier(s)
        if marks[id]?.element === s { return true }
        if inScroll == nil { inScroll = raises() }
        guard inScroll == true else { return false }
        marks[id] = LoomOverMediaMark(s)
        s.touched = true
        return true
    }

    private mutating func unmark(_ s: Element) {
        if s.kind.isTransparent, !s.isLazy {
            for c in s.children { unmark(c) }
            return
        }
        let id = ObjectIdentifier(s)
        guard marks[id]?.element === s else { return }
        marks[id] = nil
        s.touched = true
    }

    static func liftStops(_ parent: Element) -> Bool {
        parent.isLazy || parent.kind.isScroll || parent.kind == .list || parent.kind == .hlist
    }

    static func staysOverMedia(_ e: Element) -> Bool {
        var current = e
        while let parent = current.parent, !liftStops(parent) {
            if !keepsLiftedContent(parent.style) { return false }
            var after = false
            for s in parent.children {
                if after, !s.style.hidden, containsMedia(s) { return false }
                if s === current { after = true }
            }
            current = parent
        }
        return true
    }

    private static func keepsLiftedContent(_ s: ElementStyle) -> Bool {
        s.pressScale == 1 && s.opacity >= 1 && s.scale == 1 && s.scaleX == 1 && s.scaleY == 1 && s.rotation == 0
            && s.transform == .null && s.rotation3D == .null && s.cube == .null
    }

    private static func outermostLiftBlocker(_ media: Element) -> Element? {
        var found: Element?
        var current = media
        while let parent = current.parent, !liftStops(parent) {
            if !keepsLiftedContent(parent.style) { found = parent }
            current = parent
        }
        return found
    }

    private static func containsMedia(_ e: Element) -> Bool {
        if e.kind == .media { return true }
        for c in e.children where containsMedia(c) { return true }
        return false
    }
}

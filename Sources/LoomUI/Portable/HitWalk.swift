import Foundation
import LoomCore

protocol LoomHitWalkHost: LoomHitPoseHost {
    static func inHitShape(_ e: Element, _ p: CGPoint) -> Bool
    static func lazyHitWindow(_ e: Element, _ p: CGPoint) -> Range<Int>?
    func visibleOffsetY(_ e: Element) -> CGFloat
    func hitChildren(_ e: Element) -> [Element]
}

extension LoomHitWalkHost {
    func walkHit(_ e: Element, _ p: CGPoint, _ match: (Element, CGPoint) -> Bool) -> (Element, CGPoint)? {
        if e.style.hidden { return nil }
        if e.kind.isTransparent {
            let pin = e.isLazy ? e.pinnedRow : nil
            if let pin {
                for view in e.pinnedViews.reversed() { if let r = walkHit(view, CGPoint(x: p.x, y: p.y - pin.dy), match) { return r } }
            }
            if e.isLazy, let window = Self.lazyHitWindow(e, p), let rows = e.lazyRows {
                for i in window.reversed() { if let c = rows[i], pin == nil || e.pinnedShift(of: c) == nil, let r = walkHit(c, p, match) { return r } }
                return nil
            }
            for c in e.children.reversed() where e.pinnedShift(of: c) == nil { if let r = walkHit(c, p, match) { return r } }
            return nil
        }
        guard e.frame.contains(p) else { return nil }
        let own = CGPoint(x: p.x - e.frame.minX, y: p.y - e.frame.minY)
        var local = own
        if e.kind.isScroll { local.x += e.scrollOffset.x; local.y += visibleOffsetY(e) }
        for c in hitChildren(e).reversed() { if let r = walkHit(c, local, match) { return r } }
        return Self.inHitShape(e, own) && match(e, own) ? (e, own) : nil
    }

    func walkPosingHit(_ e: Element, _ p: CGPoint, _ careful: Bool, _ match: (Element, CGPoint) -> Bool) -> (Element, CGPoint)? {
        if e.style.hidden { return nil }
        if e.kind.isTransparent {
            let pin = e.isLazy ? e.pinnedRow : nil
            if let pin {
                for view in e.pinnedViews.reversed() { if let r = walkPosingHit(view, CGPoint(x: p.x, y: p.y - pin.dy), careful, match) { return r } }
            }
            if e.isLazy, let window = Self.lazyHitWindow(e, p), let rows = e.lazyRows {
                for i in window.reversed() { if let c = rows[i], pin == nil || e.pinnedShift(of: c) == nil, let r = walkPosingHit(c, p, careful, match) { return r } }
                return nil
            }
            for c in e.children.reversed() where e.pinnedShift(of: c) == nil { if let r = walkPosingHit(c, p, careful, match) { return r } }
            return nil
        }
        var p = p
        let flags = careful ? e.hitFlags : 0
        if flags & Self.hitPosed != 0 {
            guard let q = Self.unpose(e, p) else { return nil }
            p = q
        }
        let inside = e.frame.contains(p)
        guard inside || (flags & Self.hitEscapes != 0 && Self.escapesFrame(e)) else { return nil }
        let own = CGPoint(x: p.x - e.frame.minX, y: p.y - e.frame.minY)
        var local = own
        if e.kind.isScroll { local.x += e.scrollOffset.x; local.y += visibleOffsetY(e) }
        let kids = (careful ? flags : e.hitFlags) & Self.hitMovedChild != 0
        for c in hitChildren(e).reversed() { if let r = walkPosingHit(c, local, kids, match) { return r } }
        return inside && Self.inHitShape(e, own) && match(e, own) ? (e, own) : nil
    }
}

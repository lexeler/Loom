import Foundation
import LoomCore

protocol LoomPaintedHitHost: LoomHitPoseHost {
    static func inHitShape(_ e: Element, _ p: CGPoint) -> Bool
}

extension LoomPaintedHitHost {
    static func foregroundHit(_ e: Element, _ p: CGPoint) -> Bool {
        let s = e.style
        if s.hidden || s.hitThrough { return false }
        if s.aboveNatives { return paintedHit(e, p) }
        if e.kind.isTransparent { return e.children.contains { foregroundHit($0, p) } }
        var p = p
        if isPosed(e), let pose = localPose(e), isTranslation(pose) {
            p.x -= pose.m41
            p.y -= pose.m42
        }
        let f = e.frame
        if s.clip && !f.contains(p) { return false }
        let inner = CGPoint(x: p.x - f.minX - (e.kind.isScroll ? -e.scrollOffset.x : 0), y: p.y - f.minY - (e.kind.isScroll ? -e.scrollOffset.y : 0))
        return e.children.contains { foregroundHit($0, inner) }
    }

    static func paintedHit(_ e: Element, _ p: CGPoint) -> Bool {
        let s = e.style
        if s.hitThrough || s.hidden || s.opacity <= 0 { return false }
        if e.kind.isTransparent { return e.children.contains { paintedHit($0, p) } }
        var p = p
        if e.hitFlags & hitPosed != 0 {
            guard let q = unpose(e, p) else { return false }
            p = q
        }
        let f = e.frame
        if s.clip || e.kind.isScroll, !f.contains(p) { return false }
        let inner = CGPoint(x: p.x - f.minX, y: p.y - f.minY)
        if e.children.contains(where: { paintedHit($0, inner) }) { return true }
        guard f.contains(p), inHitShape(e, inner) else { return false }
        return paintsItself(e)
    }

    static func paintsItself(_ e: Element) -> Bool {
        let s = e.style
        switch e.kind {
        case .spacer:
            return false
        case .vstack, .hstack, .zstack, .list, .hlist, .grid, .wrap, .fits:
            return s.background != nil || s.borderWidth > 0 || s.shadow > 0 || s.hasEffects || s.onTap != nil || s.onDoubleTap != nil || s.onLongPress != nil
                || s.onPress != nil || s.onDrag != nil || s.onMenu != nil
        default:
            return true
        }
    }

    static func stopsClick(_ e: Element, interactive: (Element) -> Bool) -> Bool {
        let s = e.style
        guard s.opacity > 0 else { return false }
        var ancestor: Element? = e
        while let current = ancestor {
            if current.style.hitThrough { return false }
            ancestor = current.parent
        }
        if interactive(e) || s.onDrag != nil || s.onPress != nil || s.onScroll != nil || s.onMagnify != nil || s.onRotate != nil || s.onDoubleTap != nil || s.onMenu != nil || s.onDrop != nil || s.onDropHover != nil { return true }
        if e.kind.isScroll || e.kind == .list || e.kind == .hlist { return true }
        if e.kind == .media { return false }
        return paintsItself(e)
    }
}

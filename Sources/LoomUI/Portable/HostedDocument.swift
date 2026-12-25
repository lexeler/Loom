import Foundation
import LoomCore

struct LoomPosedLayer: Equatable {
    var size = CGSize.zero
    var toView = CGAffineTransform.identity

    var frame: CGRect { CGRect(origin: .zero, size: size).applying(toView) }

    var scale: CGSize {
        let frame = frame
        return CGSize(width: size.width > 0 ? frame.width / size.width : 1, height: size.height > 0 ? frame.height / size.height : 1)
    }

    func visible(in bounds: CGRect) -> CGRect {
        guard abs(toView.a * toView.d - toView.b * toView.c) > 1e-6 else { return .null }
        return bounds.applying(toView.inverted())
    }
}

struct LoomHostedDocument<Poses: LoomHitPoseHost> {
    let runtime: LoomRuntime
    let inHitShape: (Element, CGPoint) -> Bool

    func element(id: String) -> Element? {
        if runtime.root.style.id == id { return runtime.root }
        var found: Element?
        runtime.root.forEachDescendant { e in
            if found == nil, e.style.id == id { found = e }
        }
        return found
    }

    func frame(of element: Element) -> CGRect {
        var r = element.frame
        var p = element.layoutParent
        while let x = p {
            r = r.offsetBy(dx: x.frame.minX, dy: x.frame.minY)
            if x.kind.isScroll { r = r.offsetBy(dx: -x.scrollOffset.x, dy: -x.scrollOffset.y) }
            p = x.layoutParent
        }
        return r
    }

    func posedFrame(of element: Element) -> CGRect { posed(element.frame, of: element) }

    func posedLayerFrame(of element: Element) -> CGRect { posed(Self.layerFrame(of: element), of: element) }

    func posedLayerFrame(of element: Element, in root: Element) -> CGRect {
        posed(Self.layerFrame(of: element), of: element, in: root).offsetBy(dx: -root.frame.minX, dy: -root.frame.minY)
    }

    func posedLayer(of element: Element, in root: Element? = nil) -> LoomPosedLayer {
        let own = Self.layerFrame(of: element)
        var toView = CGAffineTransform(translationX: own.minX, y: own.minY), p = element === root ? nil : element.parent
        if let t = Poses.pose(element) { toView = toView.concatenating(t) }
        while let x = p {
            p = x === root ? nil : x.parent
            if x.kind.isTransparent { continue }
            let scrolled = x.kind.isScroll ? x.scrollOffset : .zero
            toView = toView.concatenating(CGAffineTransform(translationX: x.frame.minX - scrolled.x, y: x.frame.minY - scrolled.y))
            if let t = Poses.pose(x) { toView = toView.concatenating(t) }
        }
        if let root { toView = toView.concatenating(CGAffineTransform(translationX: -root.frame.minX, y: -root.frame.minY)) }
        return LoomPosedLayer(size: own.size, toView: toView)
    }

    func placedFrame(of element: Element) -> CGRect { lifted(element.frame, above: element) }

    private static func layerFrame(of element: Element) -> CGRect { element.insetsLayer ? element.frame.inset(by: element.style.padding) : element.frame }

    func posedPoint(_ local: CGPoint, in element: Element) -> CGPoint {
        posed(CGRect(x: element.frame.minX + local.x, y: element.frame.minY + local.y, width: 0, height: 0), of: element).origin
    }

    private func posed(_ frame: CGRect, of element: Element, in root: Element? = nil) -> CGRect {
        lifted(Poses.pose(element).map(frame.applying) ?? frame, above: element, in: root)
    }

    private func lifted(_ frame: CGRect, above element: Element, in root: Element? = nil) -> CGRect {
        var r = frame, p = element === root ? nil : element.parent
        while let x = p {
            p = x === root ? nil : x.parent
            if x.kind.isTransparent { continue }
            r = r.offsetBy(dx: x.frame.minX, dy: x.frame.minY)
            if x.kind.isScroll { r = r.offsetBy(dx: -x.scrollOffset.x, dy: -x.scrollOffset.y) }
            if let t = Poses.pose(x) { r = r.applying(t) }
        }
        return r
    }

    func hit(_ point: CGPoint, where match: (Element) -> Bool) -> (element: Element, local: CGPoint)? {
        hit(runtime.root, point, match)
    }

    func clickTarget(at point: CGPoint) -> Element? { hit(point, where: isClickable)?.element }

    func takesClick(at point: CGPoint) -> Bool { clickTarget(at: point) != nil }

    func click(at point: CGPoint) -> Bool {
        guard let (e, local) = hit(point, where: isClickable) else { return false }
        if runtime.hasBusy, e.isInBusySubtree { return false }
        if e.kind == .toggle {
            let flipped = Value.bool(e.style.value == 0)
            if e.style.binding != nil {
                runtime.writeBinding(e, flipped)
            } else if let change = e.style.onChange {
                runtime.perform(action: change, on: e, arguments: [flipped], directInput: true)
                return true
            }
            if let action = e.style.onTap { runtime.perform(action: action, on: e, arguments: [], directInput: true) }
            return true
        }
        guard let action = e.style.onTap else { return false }
        var arguments: [Value] = []
        if e.style.tapPoint {
            arguments = [.double(Double(local.x)), .double(Double(local.y)), .double(Double(point.x)), .double(Double(point.y)), .list([])]
        }
        runtime.perform(action: action, on: e, arguments: arguments, directInput: true)
        return true
    }

    private func isClickable(_ e: Element) -> Bool {
        if e.style.disabled { return false }
        if e.kind == .toggle { return e.style.binding != nil || e.style.onChange != nil || e.style.onTap != nil }
        return e.style.onTap != nil
    }

    private func hit(_ e: Element, _ p: CGPoint, _ match: (Element) -> Bool) -> (element: Element, local: CGPoint)? {
        if e.style.hidden { return nil }
        if e.kind.isTransparent {
            for c in e.children.reversed() { if let r = hit(c, p, match) { return r } }
            return nil
        }
        var p = p
        if Poses.isPosed(e) {
            guard let q = Poses.unpose(e, p) else { return nil }
            p = q
        }
        let inside = e.frame.contains(p)
        guard inside || Poses.escapesFrame(e) else { return nil }
        let own = CGPoint(x: p.x - e.frame.minX, y: p.y - e.frame.minY)
        var local = own
        if e.kind.isScroll { local.x += e.scrollOffset.x; local.y += e.scrollOffset.y }
        let children = e.kind == .fits ? e.children.filter { e.hostsChosenAlternative($0) } : e.children
        for c in children.reversed() { if let r = hit(c, local, match) { return r } }
        return inside && inHitShape(e, own) && match(e) ? (e, own) : nil
    }
}

import Foundation
import LoomCore

extension LoomView {
    @_spi(LoomDesktop) public func wantsAccessibilityRowProxy(_ element: Element) -> Bool {
        trust == .app && usesAccessibilityRowProxy?(element) == true
    }

    func isMountedAccessibilityRowProxy(_ element: Element) -> Bool {
        guard window != nil, !isHiddenOrHasHiddenAncestor, !element.style.hidden,
              element.style.accessibilityRole != "none", !rect(of: element).isEmpty else { return false }
        var node = element
        while let parent = node.parent {
            guard !parent.style.hidden, parent.style.accessibilityRole != "none",
                  parent.children.contains(where: { $0 === node }) else { return false }
            node = parent
        }
        return node === runtime.root
    }

    func isOffscreenAccessibilityRowProxy(_ element: Element) -> Bool {
        wantsAccessibilityRowProxy(element) && isMountedAccessibilityRowProxy(element)
            && visibleFrame(rect(of: element), of: element, inScrolls: true).isEmpty
    }

    @_spi(LoomDesktop) public func prepareAccessibilityRowAction(_ element: Element) -> Bool {
        guard wantsAccessibilityRowProxy(element) else { return true }
        guard isMountedAccessibilityRowProxy(element) else { return false }
        if isOffscreenAccessibilityRowProxy(element) {
            reveal(element, allScrollAncestors: true)
            return wantsAccessibilityRowProxy(element) && isMountedAccessibilityRowProxy(element)
        }
        return true
    }

    func reveal(_ e: Element, allScrollAncestors: Bool = false) {
        LoomAccessibilityReveal.scroll(to: e, everywhere: allScrollAncestors, isAttached: { isMountedAccessibilityRowProxy(e) }) { ancestor, distance in
            if ancestor.kind == .hscroll { scroll(ancestor, byX: distance) } else { scroll(ancestor, by: distance) }
        }
    }

    func visibleFrame(_ frame: CGRect, of e: Element, inScrolls: Bool) -> CGRect {
        var visible = frame.intersection(bounds)
        if inScrolls {
            var parent = e.layoutParent
            while let ancestor = parent {
                if ancestor.kind.isScroll { visible = visible.intersection(rect(of: ancestor)) }
                parent = ancestor.layoutParent
            }
        }
        return visible
    }
}

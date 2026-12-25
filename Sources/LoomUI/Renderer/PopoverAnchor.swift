import Foundation
import LoomCore

extension Screen {
    public func visiblePopoverAnchor(id: String) -> (element: Element, frame: CGRect)? {
        func find(in element: Element) -> (element: Element, frame: CGRect)? {
            if element.style.id == id, let frame = popoverAnchorFrame(for: element) { return (element, frame) }
            for child in element.children where element.hostsChosenAlternative(child) {
                if let found = find(in: child) { return found }
            }
            return nil
        }
        return find(in: runtime.root)
    }

    public func popoverAnchorFrame(for element: Element) -> CGRect? {
        var source = self
        var target = element
        var frame = CGRect.infinite
        while true {
            guard !target.frame.isEmpty, !target.isInactiveAlternative,
                  LoomLazyAnchor.isAttached(target, in: source.runtime) else { return nil }
            let viewport = CGRect(origin: .zero, size: source.viewport)
            let visible = LoomElementReach(target, in: viewport) { element in
                source.layer(element).bounds(CGRect(origin: .zero, size: element.layerFrame.size))
            }.visibleFrame
            guard !visible.isEmpty else { return nil }
            frame = frame.intersection(source.placement.bounds(visible))
            guard !frame.isEmpty else { return nil }
            guard let parent = source.parent else { return frame }
            guard let host = source.hostElement, parent.nested[Painter.source(host)] === source else { return nil }
            source = parent
            target = host
        }
    }
}

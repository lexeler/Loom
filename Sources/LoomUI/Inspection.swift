import Foundation
import LoomCore

extension LoomView {
    public func deepestElement(at point: CGPoint, where match: (Element) -> Bool) -> Element? {
        hit(runtime.root, point, match)?.0
    }

    public func elements(where match: (Element) -> Bool, limit: Int = 256) -> [Element] {
        RenderedInspection.elements(in: runtime.root, limit: limit, where: match)
    }

    public func isRendered(_ e: Element) -> Bool { e.rendered }

    public func deepestRenderedElement(at point: CGPoint, where match: (Element) -> Bool) -> Element? {
        RenderedInspection.hit(in: runtime.root, at: point, frame: renderedFrame, isRendered: isRendered, where: match)
    }

    public func renderedFrame(_ e: Element) -> CGRect {
        RenderedInspection.frame(e) { host in
            guard let layer = host.appKitLayer, layer.superlayer != nil, layer.isDescendant(of: content) else { return nil }
            let source = layer.presentation() ?? layer
            let target = content.presentation() ?? content
            return target.convert(source.bounds, from: source)
        }
    }

    public func outline(_ elements: [Element], color: LoomColor, fill: LoomColor? = nil) {
        outline([(elements, color, fill)])
    }

    public func outline(_ groups: [(elements: [Element], border: LoomColor, fill: LoomColor?)]) {
        drawInspectionOutlines(groups)
    }
}

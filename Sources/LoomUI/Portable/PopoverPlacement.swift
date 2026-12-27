import CLoomBridge
import LoomBridge
import LoomLayoutPlans
import Foundation
import LoomCore

public enum LoomPopoverEdge: String, CaseIterable { case above, below, left, right }

struct PopoverPlacement: Equatable {
    let body: CGRect, arrow: CGRect, side: String
    private static let floating: LoomBridgeObject? = {
        let bytes = [UInt8](LoomPlans.floating.encoded())
        return try? LoomBridgeObject(loom_popover_open(bytes, bytes.count))
    }()
    var arrowOrigin: CGPoint {
        if loomRustControls { let point = loom_popover_origin(.init(body), .init(arrow)); return CGPoint(x: point.x, y: point.y) }
        return CGPoint(x: arrow.minX - body.minX, y: arrow.minY - body.minY)
    }

    init?(_ size: CGSize, at anchor: CGRect, in bounds: CGSize, edge: LoomPopoverEdge, arrow showsArrow: Bool, cornerRadius: CGFloat) {
        if loomRustControls {
            guard let plan = Self.floating, let index = LoomPopoverEdge.allCases.firstIndex(of: edge) else { return nil }
            let result = plan.use { loom_popover_position($0, size.width, size.height, .init(anchor), bounds.width, bounds.height, UInt8(index + 1), showsArrow, cornerRadius) }
            guard result.side != 0 else { return nil }
            func rect(_ r: LoomControlRect) -> CGRect { CGRect(x: r.x, y: r.y, width: r.width, height: r.height) }
            (body, arrow, side) = (rect(result.body), rect(result.arrow), LoomPopoverEdge.allCases[Int(result.side) - 1].rawValue)
            return
        }
        guard !anchor.isEmpty else { return nil }
        let plan = ModalFloatingPlan.evaluate("popover", [
            .double(bounds.width), .double(bounds.height), .double(size.width), .double(size.height),
            .double(anchor.minX), .double(anchor.minY), .double(anchor.width), .double(anchor.height),
            .string(edge.rawValue), .int(showsArrow ? 8 : 0), .double(cornerRadius)
        ])
        body = plan.frame("body")
        guard body.width >= 2, body.height >= 2 else { return nil }
        arrow = plan.frame("arrow")
        side = plan.layoutName("edge")
    }

    static func visibleAnchor(_ target: Element, in visible: @autoclosure () -> CGRect, frame rect: (Element) -> CGRect) -> CGRect? {
        guard !target.style.hidden else { return nil }
        var frame = LoomPopoverAnchorPolicy.clippedAnchor(rect(target), bounds: visible())
        var ancestor = target.parent
        while let parent = ancestor {
            if parent.style.hidden { return nil }
            if loomRustControls ? loom_popover_clip_parent(parent.kind.isScroll, parent.style.clip, parent.kind.isTransparent) : parent.kind.isScroll || (parent.style.clip && !parent.kind.isTransparent) {
                frame = LoomPopoverAnchorPolicy.clippedAnchor(frame, bounds: rect(parent))
            }
            ancestor = parent.parent
        }
        return frame.isEmpty ? nil : frame
    }
}

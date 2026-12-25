import LoomGeometry

public struct LoomScrollRequest: Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        case anchor(String, offset: CGFloat)
        case reveal(gap: CGFloat)
        case offset(CGFloat)
        case by(CGFloat)
    }

    public let id: String
    public let target: Target
    public let animated: Bool

    public init(id: String, target: Target, animated: Bool) {
        self.id = id
        self.target = target
        self.animated = animated
    }

    public static func parseScrollTo(_ args: [Value]) -> LoomScrollRequest? {
        guard let id = args.first?.asString else { return nil }
        let anchor = args.count > 1 ? args[1].asString ?? "" : ""
        let animated = args.count > 2 ? args[2].isTruthy : true
        let offset = args.count > 3 ? args[3].asDouble ?? 0 : 0
        return LoomScrollRequest(id: id, target: .anchor(anchor, offset: offset.isFinite ? CGFloat(offset) : 0), animated: animated)
    }

    public static func parseScrollBy(_ args: [Value]) -> LoomScrollRequest? {
        guard let id = args.first?.asString else { return nil }
        guard args.count > 1, let delta = args[1].asDouble, delta.isFinite else { return nil }
        let animated = args.count > 2 ? args[2].isTruthy : true
        return LoomScrollRequest(id: id, target: .by(CGFloat(delta)), animated: animated)
    }

    public static func parseScrollToOffset(_ args: [Value]) -> LoomScrollRequest? {
        guard let id = args.first?.asString else { return nil }
        guard args.count > 1, let offset = args[1].asDouble, offset.isFinite else { return nil }
        let animated = args.count > 2 ? args[2].isTruthy : true
        return LoomScrollRequest(id: id, target: .offset(CGFloat(offset)), animated: animated)
    }

    public static func parseScrollReveal(_ args: [Value]) -> LoomScrollRequest? {
        guard let id = args.first?.asString else { return nil }
        let gap = args.count > 1 ? args[1].asDouble ?? 0 : 0
        let animated = args.count > 2 ? args[2].isTruthy : true
        return LoomScrollRequest(id: id, target: .reveal(gap: gap.isFinite ? CGFloat(gap) : 0), animated: animated)
    }
}

public enum LoomScrollTargeting {
    public static func clampedOffset(_ offset: CGFloat, contentLength: CGFloat, viewportLength: CGFloat) -> CGFloat {
        min(max(0, offset), max(0, contentLength - viewportLength))
    }

    public static func offsetShowing(_ start: CGFloat, length: CGFloat, from current: CGFloat, visible: CGFloat) -> CGFloat {
        let end = start + length
        let before = current - start, after = end - current - visible
        guard before * after < 0 else { return current }
        return abs(before) < abs(after) ? start : current + after
    }

    public static func isEndAnchor(_ anchor: String) -> Bool {
        switch anchor {
        case "bottom", "trailing", "end": return true
        default: return false
        }
    }

    public static func revealRowOffset(
        rowFrame: CGRect,
        viewportFrame: CGRect,
        scrollOffsetY: CGFloat,
        insetTop: CGFloat,
        insetBottom: CGFloat,
        gap: CGFloat
    ) -> CGFloat? {
        if rowFrame.minY >= viewportFrame.minY + insetTop,
           rowFrame.maxY <= viewportFrame.maxY - insetBottom {
            return nil
        }
        return rowFrame.minY - viewportFrame.minY + scrollOffsetY - insetTop - gap
    }

    public static func elementTargetOffset(
        elementFrame: CGRect,
        viewportFrame: CGRect,
        scrollOffset: CGPoint,
        viewportSize: CGSize,
        insetTop: CGFloat,
        insetBottom: CGFloat,
        horizontal: Bool,
        rightToLeft: Bool,
        isPager: Bool,
        anchor: String,
        offset: CGFloat
    ) -> CGFloat? {
        let start = horizontal
            ? elementFrame.minX - viewportFrame.minX + scrollOffset.x
            : elementFrame.minY - viewportFrame.minY + scrollOffset.y - insetTop
        let length = horizontal ? elementFrame.width : elementFrame.height
        let visible = horizontal ? viewportSize.width : viewportSize.height - insetTop - insetBottom
        let current = horizontal ? scrollOffset.x : scrollOffset.y
        let mirrored = horizontal && rightToLeft && !isPager
        let target: CGFloat
        switch anchor {
        case "top", "leading", "start": target = mirrored ? start + length - visible : start
        case "center": target = start - (visible - length) / 2
        case "bottom", "trailing", "end": target = mirrored ? start : start + length - visible
        default:
            if mirrored && length > visible { target = start + length - visible }
            else if start < current { target = start }
            else if start + length > current + visible { target = min(start, start + length - visible) }
            else { return nil }
        }
        return target + (mirrored ? -offset : offset)
    }
}

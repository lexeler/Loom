import Foundation
import LoomCore
import LoomGeometry

protocol FlatText {
    var size: CGSize { get }
}

protocol FlatTheme {
    associatedtype Text: FlatText
    associatedtype Shaper
    associatedtype Corners
    associatedtype Prepared

    func color(_ ref: ColorRef?, default token: String) -> LoomColor
    func colorOrNil(_ ref: ColorRef?) -> LoomColor?
    func resolvedImageScale(fallback: CGFloat) -> CGFloat
    func image(for e: Element, size: CGSize, scale: CGFloat) -> LoomPixelImage?
    static func faded(_ color: LoomColor, by opacity: CGFloat) -> LoomColor
    static func drawnCorners(_ s: ElementStyle) -> Corners?
    static func text(_ e: Element, refreshedBy shaper: Shaper?) -> Text?
    static func prepared(_ vector: LoomVector) -> Prepared
}

enum FlatOp<Theme: FlatTheme> {
    case fill(CGRect, LoomColor, CGFloat, ellipse: Bool)
    case drawnFill(CGRect, LoomColor, Theme.Corners)
    case stroke(CGRect, LoomColor, CGFloat, CGFloat)
    case text(CGRect, Theme.Text, LoomColor, Insets, Align)
    case image(CGRect, LoomPixelImage, String, scale: CGFloat, opacity: CGFloat, radius: CGFloat)
    case vector(CGRect, LoomVector, Theme.Prepared, LoomColor, LoomColor?)
    case translucent(CGRect, CGFloat, [FlatOp])

    var rect: CGRect {
        switch self {
        case let .fill(r, _, _, _), let .drawnFill(r, _, _), let .stroke(r, _, _, _), let .text(r, _, _, _, _), let .image(r, _, _, _, _, _), let .vector(r, _, _, _, _): return r
        case let .translucent(r, _, _): return r
        }
    }

    func offsetBy(dx: CGFloat, dy: CGFloat) -> FlatOp {
        switch self {
        case let .fill(r, c, radius, ellipse): return .fill(r.offsetBy(dx: dx, dy: dy), c, radius, ellipse: ellipse)
        case let .drawnFill(r, c, corners): return .drawnFill(r.offsetBy(dx: dx, dy: dy), c, corners)
        case let .stroke(r, c, w, radius): return .stroke(r.offsetBy(dx: dx, dy: dy), c, w, radius)
        case let .text(r, box, c, inset, align): return .text(r.offsetBy(dx: dx, dy: dy), box, c, inset, align)
        case let .image(r, img, mode, imgScale, alpha, radius): return .image(r.offsetBy(dx: dx, dy: dy), img, mode, scale: imgScale, opacity: alpha, radius: radius)
        case let .vector(r, v, prepared, current, tint): return .vector(r.offsetBy(dx: dx, dy: dy), v, prepared, current, tint)
        case let .translucent(r, alpha, ops):
            return .translucent(r.offsetBy(dx: dx, dy: dy), alpha, ops.map { $0.offsetBy(dx: dx, dy: dy) })
        }
    }

    static func usedWidth(_ ops: [FlatOp], size: CGSize) -> CGFloat {
        var maxX: CGFloat = 0
        for op in ops {
            switch op {
            case let .text(r, box, _, inset, align):
                maxX = max(maxX, align == .start ? r.minX + inset.leading + box.size.width + 2 : r.maxX)
            case let .translucent(_, _, content):
                maxX = max(maxX, usedWidth(content, size: size))
            default:
                maxX = max(maxX, op.rect.maxX)
            }
        }
        return min(size.width, ceil(maxX))
    }
}

struct FlatDrawing<Theme: FlatTheme> {
    typealias Op = FlatOp<Theme>

    private(set) var ops: [Op] = []
    private(set) var overlays: [[Op]] = []
    private var levels = FlatLevels()

    init() {}

    init(_ e: Element, theme: Theme, grid: LoomInterfaceScale, shaper: Theme.Shaper?, isLifted: (Element) -> Bool, skipRootBackground: Bool = false) {
        visit(e, origin: CGPoint(x: -e.frame.minX, y: -e.frame.minY), theme: theme, grid: grid, shaper: shaper, isLifted: isLifted, root: true, skipBackground: skipRootBackground)
    }

    func overlay(_ index: Int, scale: CGFloat) -> (box: CGRect, ops: [Op])? {
        let ops = overlays[index]
        guard let first = ops.first else { return nil }
        var u = first.rect
        for op in ops.dropFirst() { u = u.union(op.rect) }
        let aligned = LoomGPUIFlatScenePlan.alignedDrawBounds(minX: u.minX, minY: u.minY, maxX: u.maxX, maxY: u.maxY, scale: scale)
        let box = CGRect(x: aligned.left, y: aligned.top, width: aligned.width, height: aligned.height)
        return (box, ops.map { $0.offsetBy(dx: -box.minX, dy: -box.minY) })
    }

    mutating func lift(_ r: CGRect) {
        levels.lift(r)
    }

    mutating func append(_ op: Op) {
        let level = levels.level(of: op.rect)
        if level == 0 {
            ops.append(op)
            return
        }
        while overlays.count < level { overlays.append([]) }
        overlays[level - 1].append(op)
    }

    private mutating func visit(_ e: Element, origin: CGPoint, theme: Theme, grid: LoomInterfaceScale, shaper: Theme.Shaper?, isLifted: (Element) -> Bool, root: Bool = false, skipBackground: Bool = false) {
        let s = e.style
        if s.hidden { return }
        if isLifted(e) {
            lift(e.frame.offsetBy(dx: origin.x, dy: origin.y))
            return
        }
        if e.kind.isTransparent {
            for c in e.children { visit(c, origin: origin, theme: theme, grid: grid, shaper: shaper, isLifted: isLifted) }
            return
        }
        let frame = e.frame.offsetBy(dx: origin.x, dy: origin.y)
        let r = e.kind == .image ? frame.inset(by: s.padding) : frame
        let alpha = root ? 1 : s.opacity
        if alpha < 1, e.children.isEmpty, e.kind == .svg || e.kind == .text || s.borderWidth > 0 {
            var content = FlatDrawing()
            content.paint(e, s, in: r, alpha: 1, roundsImage: r != frame, theme: theme, grid: grid, shaper: shaper, skipBackground: skipBackground)
            if !content.ops.isEmpty { append(.translucent(r, alpha, content.ops)) }
            return
        }
        paint(e, s, in: r, alpha: alpha, roundsImage: !root || r != frame, theme: theme, grid: grid, shaper: shaper, skipBackground: skipBackground)
        let childOrigin = CGPoint(x: r.minX, y: r.minY)
        for c in e.children { visit(c, origin: childOrigin, theme: theme, grid: grid, shaper: shaper, isLifted: isLifted) }
    }

    private mutating func paint(_ e: Element, _ s: ElementStyle, in r: CGRect, alpha: CGFloat, roundsImage: Bool, theme: Theme, grid: LoomInterfaceScale, shaper: Theme.Shaper?, skipBackground: Bool = false) {
        func color(_ c: LoomColor) -> LoomColor { alpha < 1 ? Theme.faded(c, by: alpha) : c }
        switch e.kind {
        case .circle:
            if !skipBackground, let c = theme.colorOrNil(s.background ?? s.foreground) { append(.fill(r, color(c), min(r.width, r.height) / 2, ellipse: r.width == r.height)) }
        case .rect:
            if !skipBackground, let c = theme.colorOrNil(s.background ?? s.foreground) { append(.fill(r, color(c), s.cornerRadius, ellipse: false)) }
        case .divider:
            let slot = r.inset(by: s.padding)
            let ink = grid.divider(slot, slot: slot.size, vertical: e.isInRow)
            append(.fill(ink, color(theme.color(s.foreground ?? s.background, default: "separator")), 0, ellipse: false))
        default:
            if !skipBackground, let c = theme.colorOrNil(s.background) {
                if let corners = Theme.drawnCorners(s) {
                    append(.drawnFill(r, color(c), corners))
                } else {
                    append(.fill(r, color(c), s.cornerRadius, ellipse: false))
                }
            }
        }
        if s.borderWidth > 0 {
            let radius = e.kind == .circle ? min(r.width, r.height) / 2 : s.cornerRadius
            append(.stroke(r, color(theme.color(s.borderColor, default: "separator")), grid.stroke(s.borderWidth), radius))
        }
        switch e.kind {
        case .text:
            if let box = Theme.text(e, refreshedBy: shaper) { append(.text(r, box, color(theme.color(e.effectiveForeground, default: "text")), s.padding, s.textAlign)) }
        case .image:
            if !r.isEmpty, !s.image.isEmpty, let img = theme.image(for: e, size: r.size, scale: grid.density) {
                let radius = s.clip && roundsImage ? min(s.cornerRadius, min(r.width, r.height) / 2) : 0
                append(.image(r, img, s.contentMode, scale: theme.resolvedImageScale(fallback: grid.density), opacity: alpha, radius: radius))
            }
        case .svg:
            if let v = s.vector { append(.vector(r.inset(by: s.padding), v, Theme.prepared(v), theme.color(e.effectiveForeground, default: "text"), theme.colorOrNil(s.tint))) }
        default:
            break
        }
    }
}

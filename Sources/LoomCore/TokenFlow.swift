import Foundation

public enum LoomTokenFlow {
    public static let spacing = CGPoint(x: 5, y: 4)
    public static let tokenHeight: CGFloat = 22
    public static let tokenChrome: CGFloat = 34
    public static let titleInset: CGFloat = 9
    public static let clearInset: CGFloat = 8
    public static let minimumInputWidth: CGFloat = 80
    public static let minimumHeight: CGFloat = 30
    public static let maximumHeight: CGFloat = 108

    public static func layout<Widths: Collection>(widths: Widths, width: CGFloat, heightOnly: Bool = false)
        -> (origins: [CGPoint], end: CGPoint, contentHeight: CGFloat) where Widths.Element == CGFloat {
        var point = spacing
        var origins: [CGPoint] = []
        if !heightOnly { origins.reserveCapacity(widths.count) }
        var iterator = widths.makeIterator()
        var next = iterator.next()
        while let w = next {
            if !heightOnly { origins.append(point) }
            point.x += w + spacing.x
            next = iterator.next()
            let nextWidth = next ?? min(minimumInputWidth, width / 3)
            if width - (point.x + nextWidth + spacing.x) < spacing.x {
                point.x = spacing.x
                point.y += tokenHeight + spacing.y
                if heightOnly && point.y + tokenHeight + spacing.y >= maximumHeight { break }
            }
        }
        return (origins, point, max(point.y + tokenHeight + spacing.y, minimumHeight))
    }

    public static func read(_ value: Value) -> [(id: Int, title: String)] {
        (value.asList ?? []).enumerated().map { index, item in
            guard case let .record(record) = item else { return (index, item.text) }
            return (record["id"]?.asInt ?? index, record["title"]?.text ?? record["name"]?.text ?? "")
        }
    }

    public static func token(title: CGSize, clear: CGSize, rasterized: Bool = true) -> (size: CGSize, title: CGRect, clear: CGRect) {
        let size = CGSize(width: title.width + tokenChrome, height: tokenHeight)
        let clearY = (tokenHeight - clear.height) / 2
        return (size,
                CGRect(x: titleInset, y: ((tokenHeight - title.height) / 2).rounded() - (rasterized ? 1 : 0), width: title.width, height: title.height),
                CGRect(x: size.width - clearInset - clear.width, y: rasterized ? clearY.rounded() : clearY, width: clear.width, height: clear.height))
    }

    public static func input(at end: CGPoint, width: CGFloat) -> (editor: CGRect, placeholder: CGPoint) {
        (CGRect(x: end.x, y: end.y + 3, width: width - end.x - spacing.x, height: 16), CGPoint(x: end.x + 6, y: end.y + 3))
    }

    public static func clip(of editor: CGRect, in size: CGSize) -> CGRect? {
        let visible = CGRect(origin: .zero, size: size)
        guard !visible.contains(editor), !editor.isEmpty else { return nil }
        return visible.offsetBy(dx: -editor.minX, dy: -editor.minY).intersection(CGRect(origin: .zero, size: editor.size))
    }

    public static func knob(content: CGFloat, visible: CGSize, offset: CGFloat) -> CGRect? {
        guard content > visible.height else { return nil }
        let track = visible.height - 6
        let length = (track * visible.height / content).rounded()
        let progress = offset / (content - visible.height)
        return CGRect(x: visible.width - 9, y: offset + 3 + ((track - length) * progress).rounded(), width: 6, height: length)
    }
}

public struct LoomTokenHit<Token> {
    public let token: Token
    public let onClear: Bool

    public init?(at point: CGPoint, in tokens: [Token], frame: (Token) -> CGRect, clear: (Token) -> CGRect,
                 clearIsLocal: Bool = true, active: (Token) -> Bool = { _ in true }) {
        guard let token = tokens.last(where: { frame($0).contains(point) && active($0) }) else { return nil }
        let origin = frame(token).origin
        self.token = token
        onClear = clear(token).contains(clearIsLocal ? CGPoint(x: point.x - origin.x, y: point.y - origin.y) : point)
    }
}

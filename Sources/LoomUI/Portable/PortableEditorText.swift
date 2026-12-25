#if LOOM_PORTABLE
import Foundation
import LoomCore

public struct LoomEditorLineRules {
    public var line: (_ proposed: CGRect, _ character: Int) -> CGRect
    public var before: (_ character: Int) -> CGFloat
    public var after: (_ character: Int) -> CGFloat

    public init(line: @escaping (_ proposed: CGRect, _ character: Int) -> CGRect, before: @escaping (_ character: Int) -> CGFloat, after: @escaping (_ character: Int) -> CGFloat) {
        (self.line, self.before, self.after) = (line, before, after)
    }
}

public final class LoomEditorText {
    let layout: TextEditorTypesetterLayout
    var refresh: () -> Void = {}

    public convenience init(width: CGFloat, padding: CGFloat = 5) { self.init(TextEditorTypesetterLayout(width: width, padding: padding)) }

    init(_ layout: TextEditorTypesetterLayout) { self.layout = layout }

    public var text: NSMutableAttributedString { layout.storage }

    public var width: CGFloat {
        get { layout.width }
        set { layout.width = min(newValue, TextEditorTypesetSettings.unlimited) }
    }

    public var padding: CGFloat {
        get { layout.padding }
        set { layout.padding = newValue }
    }

    public var rules: LoomEditorLineRules? {
        didSet { layout.rules = rules.map { TextEditorLineRules(line: $0.line, before: $0.before, after: $0.after) } }
    }

    private var whole: NSRange { NSRange(location: 0, length: layout.text.length) }

    public var usedRect: CGRect {
        let used = layout.used
        return used.isNull ? .zero : used
    }

    public var firstBaseline: CGPoint? {
        guard whole.length > 0 else { return nil }
        let line = layout.line(at: 0), origin = layout.glyphOrigin(at: 0)
        return CGPoint(x: line.rect.minX + origin.x, y: line.rect.minY + origin.y)
    }

    public var lines: [(range: NSRange, used: CGRect)] {
        var found: [(range: NSRange, used: CGRect)] = [], location = 0
        while location < whole.length {
            let line = layout.line(at: location)
            found.append((line.range, line.used))
            location = NSMaxRange(line.range)
        }
        return found
    }

    public var endsWithEmptyLine: Bool { layout.lastEmptyLine.height > 0 }

    public func invalidate() {
        layout.invalidate()
        refresh()
    }

    public func segments(of range: NSRange) -> [(range: NSRange, bounds: CGRect, line: CGRect)] {
        layout.segments(of: NSIntersectionRange(range, whole)).map { ($0.range, $0.bounds, $0.line) }
    }

    public func boxes(of range: NSRange) -> [CGRect] { layout.segments(of: NSIntersectionRange(range, whole)).map(\.box) }

    public func range(in area: CGRect) -> NSRange {
        var found: NSRange?
        layout.drawn(in: area) { line, start, _ in
            let range = line.range.moved(start)
            found = found.map { NSUnionRange($0, range) } ?? range
        }
        return found ?? NSRange(location: 0, length: 0)
    }

    public func index(at point: CGPoint) -> Int { layout.hit(point).character }

    public func setInk(_ color: LoomColor?, in range: NSRange) {
        layout.setInk(color, in: NSIntersectionRange(range, whole))
        refresh()
    }

    public func draw(_ range: NSRange, at origin: CGPoint) {
        guard let canvas = LoomTextCanvas.current, let drawing = drawing(of: range, scale: 1) else { return }
        canvas.add(drawing, size: drawing.size, at: origin)
    }

    private func drawing(of range: NSRange, scale: CGFloat) -> LoomHostTextLayout? {
        let shown = NSIntersectionRange(range, whole)
        guard shown.length > 0 else { return nil }
        guard shown != whole else { return layout.drawing(in: layout.used, scale: scale) }
        let part = TextEditorTypesetterLayout(width: layout.width, padding: layout.padding)
        part.rules = layout.rules
        part.setText(layout.text)
        part.setInk(.clear, in: NSRange(location: 0, length: shown.location))
        part.setInk(.clear, in: NSRange(location: NSMaxRange(shown), length: whole.length - NSMaxRange(shown)))
        return part.drawing(in: part.used, scale: scale)
    }
}

public struct LoomEditorParagraph: Hashable {
    public var alignment: LoomLabelAlignment = .natural
    public var firstIndent: CGFloat = 0
    public var indent: CGFloat = 0
    public var spacingBefore: CGFloat = 0
    public var spacingAfter: CGFloat = 0
    public var lineHeightMultiple: CGFloat = 0

    public init() {}

    public var attribute: AnyObject {
        var style = alignment.paragraph
        (style.firstIndent, style.indent, style.spacingBefore) = (firstIndent, indent, spacingBefore)
        (style.spacing, style.lineHeightMultiple) = (spacingAfter, lineHeightMultiple)
        return TextEditorParagraphValue(style)
    }
}
#endif

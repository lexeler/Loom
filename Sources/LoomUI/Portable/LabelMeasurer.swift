#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomGeometry

final class LoomLabelMeasurer: TextMeasurer {
    var theme = LoomTheme.light
    var measuresMedia: LoomNativeControlMeasure?
    var measuresControls: LoomNativeControlMeasure?

    func measureControl(_ element: Element, maxWidth: CGFloat) -> CGSize? {
        if element.kind == .media { return measuresMedia?(element, maxWidth) }
        return measuresControls?(element, maxWidth)
    }

    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { shaped(element, maxWidth: maxWidth)?.size ?? .zero }

    func imageSize(_ element: Element) -> CGSize {
        let style = element.style
        if style.width == nil, style.height == nil, !style.image.isEmpty, let image = theme.contextImages?[style.image] ?? theme.images?(style.image) {
            return image.pointSize(scale: theme.resolvedImageScale(fallback: 2))
        }
        let side = theme.font(element.effectiveFont).pointSize + 4
        let width = style.width.flatMap { $0.isFinite ? $0 : nil }, height = style.height.flatMap { $0.isFinite ? $0 : nil }
        return CGSize(width: width ?? height ?? side, height: height ?? width ?? side)
    }

    func firstBaseline(_ element: Element) -> CGFloat? {
        element.kind == .text ? LoomTextBaseline.first(theme.font(element.effectiveFont)) : nil
    }

    func textBrokeLines(_ element: Element) -> Bool? { shaped(element, maxWidth: element.frame.width).map { $0.lines.count > 1 } }

    private func shaped(_ element: Element, maxWidth: CGFloat) -> LoomCoreTextBackend.Shaped? {
        let style = element.style
        let font = theme.font(element.effectiveFont)
        let text: String
        if !style.spans.isNull {
            text = LoomSpans.parse(style.spans).string
        } else if style.markdown == LoomRichMarkdown.mode {
            text = LoomRichMarkdown.parse(style.text).string
        } else {
            text = style.markdown.isEmpty ? style.text : LoomMarkdown.parse(style.text, bold: style.markdown != LoomMarkdown.linksOnly).string
        }
        let label = LoomCoreTextBackend.Label(text, font: font, kern: style.kerning != 0 ? style.kerning : nil)
        return label.stacked(width: min(maxWidth, .greatestFiniteMagnitude), lineLimit: style.lineLimit > 0 ? style.lineLimit : nil, mode: style.lineLimit == 1 ? .singleLine : .standard)
    }
}
#endif

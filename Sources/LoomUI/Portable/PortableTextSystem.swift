#if LOOM_PORTABLE
import Foundation
import LoomCore

extension TextSystem {
    static func fieldMetrics(_ font: LoomFont) -> (height: CGFloat, baseline: CGFloat)? {
        let line = LoomFieldLine(ascent: font.lineAscent, descent: font.lineDescent)
        return (line.height, line.baseline)
    }

    static func attributedLineWidth(_ line: LoomShapedLine) -> CGFloat { LoomTypesetter.lineWidth(line) }

    static func attributedLineContainsRightToLeftRuns(_ line: LoomShapedLine) -> Bool { line.containsRightToLeft }

    static func truncate(_ original: LoomShapedLine, maxWidth: CGFloat, truncation: LoomLineTruncation,
                         token: () -> LoomShapedLine) -> (line: LoomShapedLine, truncated: Bool, source: LoomShapedLine?) {
        let result = LoomTypesetter.truncate(original, maxWidth: maxWidth, truncation: truncation, token: token)
        return (result.line, result.truncated, result.truncated ? original : nil)
    }

    private static func width(_ title: String, font: LoomFont) -> CGFloat {
        ceil(LoomCoreTextBackend.line(title, font: font).metrics.inkWidth)
    }

    static func controlSize(_ element: Element, maxWidth: CGFloat, theme: LoomTheme) -> CGSize? {
        func chip(_ title: String) -> CGFloat { width(title, font: .systemFont(ofSize: ChartLegendChipLayout.fontSize, weight: .medium)) }
        switch element.kind {
        case .tokenField:
            let width = maxWidth.isFinite ? maxWidth : 200
            let font = theme.nativeFonts["tokenTitle"] ?? .systemFont(ofSize: 14)
            let widths = LoomInputToken.list(element.style.steps).map { min(Self.width($0.title, font: font), width - 40) + LoomTokenFlow.tokenChrome }
            let height = LoomTokenFlow.layout(widths: widths, width: width, heightOnly: true).contentHeight
            return CGSize(width: width, height: min(height, LoomTokenFlow.maximumHeight))
        case .chartLegend: return ChartLegendState.measure(series: element.style.series, maxWidth: maxWidth, textWidth: chip)
        case .chart: return ChartLegendState.measureChart(options: element.style.chartOptions, maxWidth: maxWidth, textWidth: chip)
        default: return nil
        }
    }

    static func naturalSymbolSize(_ element: Element) -> CGSize? { nil }
}

extension LoomMultilineField {
    static func lineHeight(_ font: LoomFont) -> CGFloat { ceil(font.lineAscent + font.lineDescent) }

    static func lines(_ text: String, font: LoomFont, width: CGFloat, limit: Int) -> Int {
        let label = LoomCoreTextBackend.Label(text, font: font), breaker = label.breaker
        var count = 0, start = 0
        while start < label.length, count < limit {
            start += breaker.count(at: start, width: max(1, width))
            count += 1
        }
        if text.hasSuffix("\n") { count += 1 }
        return min(max(1, count), max(1, limit))
    }
}

extension TextBox {
    func inkSpan(_ line: LoomShapedLine, at origin: CGPoint) -> (top: CGFloat, bottom: CGFloat) {
        let bounds = LoomEmbeddedText.inkBounds(lines: [line], origins: [origin])
        return bounds.isNull ? (origin.y, origin.y) : (bounds.minY - CGFloat(TextBox.inkPad), bounds.maxY + CGFloat(TextBox.inkPad))
    }
}
#endif

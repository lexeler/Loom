import Foundation
import LoomCore

final class CounterBox {
    struct Key: Equatable {
        let text: String
        let font: FontSpec
        let count: String?
        var secret = false
    }

    typealias Segment = LoomCounterText.Segment

    let key: Key
    let segments: [Segment]
    let boxes: [TextBox]
    let offsets: [CGFloat]
    let advances: [CGFloat]
    let size: CGSize
    let baseline: CGFloat
    let mid: CGFloat
    let morphHeight: CGFloat

    init(key: Key, segments: [Segment], boxes: [TextBox], offsets: [CGFloat], advances: [CGFloat], size: CGSize, baseline: CGFloat, mid: CGFloat, morphHeight: CGFloat) {
        self.key = key
        self.segments = segments
        self.boxes = boxes
        self.offsets = offsets
        self.advances = advances
        self.size = size
        self.baseline = baseline
        self.mid = mid
        self.morphHeight = morphHeight
    }

    static func segments(_ text: String, count: String) -> [Segment] { LoomCounterText.segments(text, count: count) }

    static func digitSwap(_ previous: CounterBox, key: Key, segments: [Segment], box: (String) -> TextBox) -> CounterBox? {
        guard LoomCounterRuntimePlan.canReuseDigitSwap(previousBoxCount: previous.boxes.count, previousOffsetCount: previous.offsets.count, nextSegmentCount: segments.count), let changed = LoomCounterRuntimePlan.swappedDigits(from: previous.segments, to: segments) else { return nil }
        var boxes = previous.boxes
        for i in changed { boxes[i] = box(segments[i].text) }
        return CounterBox(key: key, segments: segments, boxes: boxes, offsets: previous.offsets, advances: previous.advances, size: previous.size, baseline: previous.baseline, mid: previous.mid, morphHeight: previous.morphHeight)
    }

    static func numericValue(_ segments: [Segment]) -> Int { LoomCounterText.numericValue(segments) }
}

extension TextSystem {
    func counterBox(_ e: Element) -> CounterBox {
        let s = e.style, isSecret = !s.secretText.isEmpty
        let text = isSecret ? secretText(for: s.secretText, format: s.secretFormat) ?? "" : s.text
        var font = e.effectiveFont
        if LoomCounterRuntimePlan.shouldForceDigits(monospaced: font.monospaced) { font.digits = true }
        let key = CounterBox.Key(text: text, font: font, count: s.counterCount, secret: isSecret)
        if let c = e.textLayout as? CounterBox, c.key == key { return c }
        func textKey(_ t: String) -> TextKey {
            var key = TextKey(text: t, font: font, lineLimit: 1, align: .start, strike: false, underline: false)
            key.secret = isSecret
            return key
        }
        let segments = CounterBox.segments(text, count: s.counterCount ?? text)
        if let previous = e.textLayout as? CounterBox, previous.key.font == font, previous.key.secret == isSecret, let c = CounterBox.digitSwap(previous, key: key, segments: segments, box: { box(for: textKey($0)) }) {
            e.textLayout = c
            return c
        }
        var boxes = segments.map { box(for: textKey($0.text)) }
        let whole = box(for: textKey(text))
        var offsets: [CGFloat] = []
        var advances: [CGFloat] = []
        if let line = whole.lines.first {
            var u = 0
            for (i, seg) in segments.enumerated() {
                let range = NSRange(location: u, length: seg.text.utf16.count)
                let spans = line.visualSpans(range)
                let left = spans[0].lowerBound + whole.origins[0].x, width = spans[spans.count - 1].upperBound - spans[0].lowerBound
                u = NSMaxRange(range)
                if !seg.numeric, line.containsRightToLeft {
                    boxes[i] = whole.piece(TextPieceRange(from: range.location, to: u))
                    offsets.append(0)
                    advances.append(LoomCounterRuntimePlan.rtlAdvance(left: left, width: width))
                } else {
                    offsets.append(left)
                    advances.append(width)
                }
            }
        } else {
            var x: CGFloat = 0
            for b in boxes { offsets.append(x); advances.append(b.size.width); x += b.size.width }
        }
        let height = boxes.reduce(whole.size.height) { max($0, $1.size.height) }
        let baseline = whole.origins.first?.y ?? boxes.first?.origins.first?.y ?? 0
        let nsFont = cachedFont(font)
        let c = CounterBox(key: key, segments: segments, boxes: boxes, offsets: offsets, advances: advances, size: CGSize(width: whole.size.width, height: height), baseline: baseline, mid: LoomCounterRuntimePlan.midpointY(baseline: baseline, capHeight: nsFont.capHeight), morphHeight: LoomCounterRuntimePlan.morphHeight(ascender: nsFont.ascender, descender: nsFont.descender))
        e.textLayout = c
        return c
    }
}

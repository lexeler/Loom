import Foundation

struct LoomParagraphShaper {
    private typealias Block = LoomParagraphBlock
    private typealias Shape = LoomParagraphShape

    private struct Slot {
        let baseline: CGFloat
        var leading: CGFloat
        var breakWidth: CGFloat
        var extraWidth: CGFloat
        let minimumWidth: CGFloat
    }

    private let paragraph: LoomParagraph
    private let breaker: LoomLineBreaking
    private let options: LoomParagraphOptions
    private let width: CGFloat
    private let font: LoomFont
    private let height: CGFloat
    private let spacing: CGFloat
    private let lift: CGFloat
    private let matchesTextView: Bool
    private var cursor = 0
    private var breakInset: CGFloat = 0
    private var openBlockID: Int?
    private var lineBlocks: [Shape.Block] = []
    private var decorations = LoomParagraphDecorations()
    private var result: Shape

    init(paragraph: LoomParagraph, width: CGFloat, font: LoomFont, options: LoomParagraphOptions) {
        self.paragraph = paragraph
        breaker = paragraph.shaped.lineBreaker(offset: 100)
        self.options = options
        self.width = width
        self.font = font
        height = LoomTextBaseline.lineHeight(font)
        spacing = options.lineSpacing ?? floor(height * 0.12)
        if let reference = options.baselineReferenceFont {
            lift = LoomTextBaseline.lift(font, lineHeight: height, spacing: spacing, matching: reference)
        } else {
            lift = LoomTextBaseline.lift(font, lineHeight: height, spacing: spacing)
        }
        matchesTextView = options.rules == .textView
        result = Shape(options: options)
        result.lineHeight = height
    }

    mutating func shape() -> LoomParagraphShape {
        while cursor < paragraph.label.length, appendLine() {}
        if matchesTextView, cursor == paragraph.label.length { _ = openBlock(paragraph.blocks.block(at: cursor - 1)) }
        let endsAtLimit = result.lines.last?.isLastAllowedLine ?? false
        if !result.lines.isEmpty, !(matchesTextView && endsAtLimit) { result.size.height += spacing }
        result.blocks = mergedBlocks()
        result.embeddedItems = decorations.placedEmbeddedItems(in: result)
        result.decorations = decorations.items
        if options.fillsWidth { result.size.width = max(result.size.width, width) }
        return result
    }

    private mutating func appendLine() -> Bool {
        let block = paragraph.blocks.block(at: cursor)
        let startsBlock = openBlock(block)
        let slot = makeSlot(in: block)
        let isLast = result.lines.count + 1 == options.lineLimit
        let count = isLast && slot.breakWidth > 0 ? 1 : breaker.suggestedCount(at: cursor, width: slot.breakWidth)
        guard count > 0 else { return false }

        let line = isLast ? lastLine(in: slot) : breaker.line(at: cursor, count: count, offset: nil)
        let range = isLast ? sourceRange(of: line) : NSRange(location: cursor, length: count)
        let isRightToLeft = LoomTextDirection.isRightToLeftLine(result.lines.count, lineLimit: options.lineLimit, starts: line.startsRightToLeft, contains: line.containsRightToLeft)
        let frame = CGRect(x: slot.leading, y: slot.baseline, width: ceil(line.metrics.inkWidth), height: height)
        let shaped = Shape.Line(line: line, range: range, frame: frame,
                                flush: flush(isRightToLeft: isRightToLeft), isLastAllowedLine: isLast,
                                isRightToLeft: isRightToLeft, startsInBlock: block != nil)
        if !result.lines.isEmpty { result.size.height += spacing }
        result.size.width = max(result.size.width, frame.width + (isLast && isRightToLeft ? 0 : slot.extraWidth), slot.minimumWidth)
        result.size.height += isLast && matchesTextView ? height + spacing : height
        if paragraph.hasDecorations {
            decorations.append(shaped, at: result.lines.count, start: cursor, isTruncated: result.truncated,
                               paragraph: paragraph, font: font)
        }
        result.lines.append(shaped)
        guard !isLast else { return false }

        appendBlock(behind: shaped, slot: slot, startsBlock: startsBlock)
        cursor += count
        if let block, paragraph.blocks.block(at: cursor)?.id != block.id { result.size.height += block.padding * 1.5 }
        return true
    }

    private mutating func openBlock(_ block: Block?) -> Bool {
        defer { openBlockID = block?.id }
        guard let block, block.id != openBlockID else { return false }
        if matchesTextView {
            result.size.height += block.padding + spacing
            result.size.height += block.headerSize.height
        } else {
            result.size.height += block.padding + spacing + block.headerSize.height
        }
        return true
    }

    private mutating func makeSlot(in block: Block?) -> Slot {
        let inset = (block?.padding ?? 0) * 2
        var extraWidth: CGFloat = 0
        var minimumWidth: CGFloat = 0
        if let block {
            breakInset = inset + block.trailingInset
            extraWidth = breakInset
            minimumWidth = block.headerSize.width + breakInset
        }
        var baseline = options.baselineOffset + floor(result.size.height + height - spacing * 2) + lift
        if !result.lines.isEmpty { baseline += spacing }
        var slot = Slot(baseline: baseline, leading: inset, breakWidth: width - breakInset, extraWidth: extraWidth, minimumWidth: minimumWidth)
        if let cutout = options.cutouts.topLeading ?? options.cutouts.topTrailing,
           baseline < cutout.height + spacing, baseline + height > -spacing {
            slot.leading = options.cutouts.topLeading?.width ?? 0
            slot.breakWidth = max(1, width - cutout.width) - breakInset
            slot.extraWidth = cutout.width
        }
        return slot
    }

    private mutating func lastLine(in slot: Slot) -> LoomShapedLine {
        let reserve = options.cutouts.bottomTrailing?.width ?? 0
        func ellipsis() -> LoomShapedLine {
            paragraph.label.ellipsis(font: font, color: options.truncationColor ?? visibleColor(near: truncationIndex(in: slot)))
        }
        let fitted = breaker.paragraphEndLine(from: cursor, maxWidth: width - reserve, truncation: options.truncation, token: ellipsis).map { (line: $0, truncated: true) }
            ?? breaker.truncated(breaker.rest(at: cursor, offset: 0), maxWidth: width, reserve: reserve, truncation: options.truncation, token: ellipsis)
        if fitted.truncated { result.truncated = true }
        return fitted.line
    }

    private func sourceRange(of line: LoomShapedLine) -> NSRange {
        NSIntersectionRange(line.characterRange, NSRange(location: 0, length: paragraph.label.length))
    }

    private func truncationIndex(in slot: Slot) -> Int {
        guard slot.breakWidth > 0 else { return cursor }
        return breaker.clusterEnd(at: cursor, width: slot.breakWidth)
    }

    private func visibleColor(near index: Int) -> LoomColor {
        let text = paragraph.label
        func visibleColor(_ location: Int, range: inout NSRange) -> LoomColor? {
            let value = text.foregroundColor(at: location, effectiveRange: &range) ?? .fallbackInk
            return value.alpha > 0 ? value : nil
        }
        let start = min(max(index, 0), text.length - 1)
        var location = start
        while location >= 0 {
            var range = NSRange()
            if let color = visibleColor(location, range: &range) { return color }
            location = range.location - 1
        }
        location = start + 1
        while location < text.length {
            var range = NSRange()
            if let color = visibleColor(location, range: &range) { return color }
            location = NSMaxRange(range)
        }
        return .fallbackInk
    }

    private func flush(isRightToLeft: Bool) -> CGFloat {
        guard isRightToLeft else { return options.penFlush }
        if options.penFlush == 0 { return 1 }
        return options.penFlush == 1 ? 0 : options.penFlush
    }

    private mutating func appendBlock(behind line: Shape.Line, slot: Slot, startsBlock: Bool) {
        guard let index = paragraph.blocks.lastIndex(intersecting: line.range) else { return }
        let block = paragraph.blocks[index]
        let padding = block.padding * 2
        let header = startsBlock ? block.headerSize.height : 0
        let frame = CGRect(x: 0, y: line.frame.minY - height - header,
                           width: max(line.frame.width + max(padding + block.trailingInset, slot.extraWidth), slot.minimumWidth),
                           height: height + padding + header)
        lineBlocks.append(.init(index: index, firstLine: line.range, frame: frame))
    }

    private func mergedBlocks() -> [Shape.Block] {
        guard let width = lineBlocks.map(\.frame.width).max() else { return [] }
        var merged: [Shape.Block] = []
        for entry in lineBlocks {
            if let previous = merged.last, paragraph.blocks[previous.index].id == paragraph.blocks[entry.index].id,
               previous.frame.intersects(entry.frame) {
                merged[merged.count - 1].frame = previous.frame.union(entry.frame)
            } else {
                merged.append(entry)
            }
        }
        for index in merged.indices { merged[index].frame.size.width = width }
        return merged
    }
}

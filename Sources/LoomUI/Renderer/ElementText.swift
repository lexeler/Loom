import Foundation
import LoomCore

public final class ElementText {
    private static let widthsKept = 3
    private let stamp: UInt32
    private let generation: Int
    let content: Typesetter.Content
    private let key: Typesetter.Key
    private var blocks: [(width: CGFloat, block: TextBlock)] = []
    var measured: TextBlock?

    init(_ e: Element, _ content: Typesetter.Content, generation: Int) {
        stamp = e.styleStamp
        self.generation = generation
        self.content = content
        key = Typesetter.Key(e.style, content)
        measured = Self.measured(e)
        if let known = e.textLayout as? ElementText, known.key == key { blocks = known.blocks }
    }

    static func measured(_ e: Element) -> TextBlock? { (e.textLayout as? ElementText)?.measured ?? e.textLayout as? TextBlock }

    func serves(_ e: Element, generation: Int) -> Bool {
        stamp == e.styleStamp && self.generation == generation && key.indentsFromRight == e.style.indentsFromRight
    }

    func block(width: CGFloat, make: () -> TextBlock) -> TextBlock {
        if let known = blocks.first(where: { $0.width == width || $0.block.layout.serves(width) }) { return known.block }
        let made = make()
        if blocks.count == Self.widthsKept { blocks.removeFirst() }
        blocks.append((width, made))
        return made
    }
}

extension Typesetter.Key {
    public init(_ s: ElementStyle, _ content: Typesetter.Content, width: Double = .infinity) {
        let isCounter = !s.counter.isEmpty
        self.init(spans: content.spans, quotes: content.quotes, width: isCounter ? .infinity : width, limit: isCounter ? 1 : s.lineLimit, truncation: Typesetter.Truncation(s.truncation),
                  indent: Double(s.firstLineIndent), indentsFromRight: s.indentsFromRight, lineHeight: content.lineHeight, base: content.base, natural: s.naturalTextAlignment, smooth: s.smoothFonts, secret: content.secret)
    }
}

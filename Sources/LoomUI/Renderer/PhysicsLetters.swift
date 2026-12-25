#if !os(Android)
import CLoomHost
import Foundation
import Loom2D
import LoomCore

struct WeakPhysicsLetters {
    weak var value: DesktopPhysicsLetters?
}

final class DesktopPhysicsLetters: LoomPhysicsLetters {
    static let maxLetters = 4000

    private struct Entry {
        let piece: LoomTextPiece
        let frame: CGRect
    }

    let frames: [CGRect]
    private var entries: [Entry]
    private var transforms: [P2LetterTransform]
    private weak var element: Element?
    private weak var type: Typesetter?
    private let block: TextBlock
    private let text: String
    private let align: Align
    private let width: Double
    private let origin: CGPoint
    private var ended = false
    private var onEnd: (() -> Void)?

    var isActive: Bool {
        guard !ended, let element, let type, element.kind == .text else { return false }
        let current = type.placed(element)
        return current.block === block && current.string == text && current.align == align && current.width == width && current.origin == origin
    }

    init?(element: Element, type: Typesetter, onEnd: (() -> Void)? = nil) {
        guard element.kind == .text else { return nil }
        let placed = type.placed(element)
        let block = placed.block
        let string = placed.string
        let bytes = string.utf8
        var entries: [Entry] = []
        var frames: [CGRect] = []
        for line in 0..<block.lines {
            let cut = block.truncated && line == block.lines - 1
            let start = min(block.start(line), bytes.count)
            let end = cut ? bytes.count : min(block.end(line), bytes.count)
            guard start <= end else { continue }
            var from = start
            let startIndex = bytes.index(bytes.startIndex, offsetBy: start)
            let endIndex = bytes.index(bytes.startIndex, offsetBy: end)
            for character in string[startIndex..<endIndex] {
                let next = from + character.utf8.count
                defer { from = next }
                guard !character.isWhitespace else { continue }
                guard entries.count < Self.maxLetters else {
                    for entry in entries where entry.piece.id != 0 { loom_text_free(entry.piece.id) }
                    return nil
                }
                var piece = loom_text_piece(block.id, UInt32(from), UInt32(next), false)
                if piece.id == 0, cut { piece = loom_text_piece(block.id, UInt32(from), UInt32(next), true) }
                guard piece.id != 0, piece.count > 0 else {
                    if piece.id != 0 { loom_text_free(piece.id) }
                    continue
                }
                let extent = block.extent(line, from..<next)
                let baseline = Double(placed.origin.y) + block.baselines[line]
                let left = Double(placed.origin.x) + block.lead(line, width: placed.width, align: placed.align) + extent.left
                let frame = CGRect(x: left, y: baseline - block.ascent, width: extent.right - extent.left, height: block.ascent + block.descent)
                entries.append(Entry(piece: piece, frame: frame))
                frames.append(frame)
            }
        }
        guard !entries.isEmpty else { return nil }
        self.element = element
        self.type = type
        self.block = block
        self.text = string
        self.align = placed.align
        self.width = placed.width
        self.origin = placed.origin
        self.entries = entries
        self.frames = frames
        self.transforms = Array(repeating: P2LetterTransform(dx: 0, dy: 0, cos: 1, sin: 0), count: entries.count)
        self.onEnd = onEnd
    }

    deinit { end() }

    func setTransform(_ index: Int, _ transform: P2LetterTransform) {
        guard !ended, transforms.indices.contains(index) else { return }
        transforms[index] = transform
    }

    func end() {
        guard !ended else { return }
        ended = true
        for entry in entries where entry.piece.id != 0 { loom_text_free(entry.piece.id) }
        entries = []
        transforms = []
        onEnd?()
        onEnd = nil
    }

    func draw(_ placed: Typesetter.Placed, _ c: Canvas, _ visible: Area) -> Bool {
        guard isActive else { return false }
        c.backgrounds(of: placed)
        for i in entries.indices {
            let entry = entries[i]
            let tf = transforms[i]
            let cx = Double(entry.frame.midX)
            let cy = Double(entry.frame.midY)
            let away = Affine.translation(-cx, -cy)
            let back = Affine.translation(cx + Double(tf.dx), cy + Double(tf.dy))
            let turn = Affine(a: Double(tf.cos), b: Double(tf.sin), c: -Double(tf.sin), d: Double(tf.cos))
            var pieceCanvas = c
            pieceCanvas.t = away.then(turn).then(back).then(c.t)
            if pieceCanvas.turned(visible, { inner, _ in inner.textPiece(entry.piece, of: placed) }) { continue }
            if !pieceCanvas.t.isStraight { pieceCanvas.t = away.then(back).then(c.t) }
            pieceCanvas.textPiece(entry.piece, of: placed)
        }
        return true
    }
}
#endif

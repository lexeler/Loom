import Foundation
import LoomCore

public struct ShownLetters {
    var text: String
    var copies: [(offset: Double, opacity: Double)] = []
    var opacity = 1.0
    var copyInk: Ink?
}

enum KeyframeMoment {
    case own(Double)
    case retimed(LoomKeyframeWarp)

    var progress: Double {
        switch self {
        case let .own(progress): return progress
        case let .retimed(warp): return warp.progress
        }
    }

    func value(of track: LoomKeyframeTrack) -> Double? {
        let value: Double
        switch self {
        case let .own(progress): value = track.value(at: progress)
        case let .retimed(warp): value = track.value(at: warp)
        }
        return value.isFinite ? value : nil
    }
}

struct KeyframeRetiming {
    private weak var owner: Element?
    private var isOver = false

    init(by owner: Element) { self.owner = owner }

    private var timeline: LoomKeyframeTimeline? { owner?.style.keyframes?.timeline }

    var isRunning: Bool { !isOver && timeline != nil }

    mutating func moment(at time: Double, duration: Double, ends: Bool, own: Double?) -> KeyframeMoment? {
        if isOver { return nil }
        guard let timeline else { return own.map { .own($0) } }
        let warp = LoomKeyframeWarp(timeline, since: timeline.since, duration: duration, at: time)
        if warp == nil, ends { isOver = true }
        return warp.map { .retimed($0) }
    }
}

struct LetterTrack {
    let isSampled: Bool
    private let texts: [String]
    private let keys: [Double]
    private let copies: [(offset: LoomKeyframeTrack, fade: LoomKeyframeTrack)]
    private let copyColor: ColorRef?

    init?(_ k: LoomKeyframes, for element: Element, isSampled: Bool, y: LoomKeyframeTrack?) {
        guard element.kind == .text, let values = k.lists["text"] else { return nil }
        let s = element.style, isEmpty = s.rawText.isEmpty && s.markdown.isEmpty && s.spans.isNull && s.secretText.isEmpty
        self.isSampled = isSampled && isEmpty
        texts = values.map { $0.asString ?? "" }
        keys = k.stepKeys(values.count)
        copies = self.isSampled ? y.flatMap { k.copies?.tracks(alongside: $0) } ?? [] : []
        copyColor = k.copies.flatMap { ColorRef($0.color) }
    }

    func shown(at moment: KeyframeMoment, opacity: Double, palette: Palette) -> ShownLetters {
        var shown = ShownLetters(text: texts[LoomKeyframes.step(at: moment.progress, of: texts.count, in: keys)])
        guard !copies.isEmpty else { return shown }
        shown.opacity = opacity
        shown.copyInk = palette.ink(copyColor, "secondary")
        shown.copies = copies.map { (moment.value(of: $0.offset) ?? 0, min(1, max(0, moment.value(of: $0.fade) ?? 0))) }
        return shown
    }
}

extension Painter {
    public func draw(_ letters: ShownLetters, _ e: Element, ink: Ink?, _ c: Canvas, _ inner: CGRect) {
        guard !letters.text.isEmpty else { return }
        func draw(_ ink: Ink?, _ c: Canvas) {
            let content = type.content(e, showing: letters.text, ink: ink), block = type.block(e, content: content, width: inner.width)
            let y = Double(inner.minY) + max(0, Double((inner.height - block.size.height) / 2).rounded())
            drawText(block, c, x: Double(inner.minX), y: y, width: Double(inner.width), align: e.style.textAlign, tint: content.tint)
        }
        if letters.opacity > 0 { draw(ink, c.moved(0, 0, opacity: letters.opacity)) }
        for copy in letters.copies where copy.opacity > 0 { draw(letters.copyInk, c.moved(0, copy.offset, opacity: copy.opacity)) }
    }
}

import Foundation
import LoomCore

final class PreparedRows {
    static let viewportsAhead = 3
    static let fewestRows = 4
    static let busyUnits = 256

    private final class Track {
        weak var list: Element?
        weak var mark: Element?
        var place: CGFloat = 0
        var direction = 0
        var span = 0...0
        let texts = PreparedTexts()

        init(_ list: Element) { self.list = list }
    }

    private var tracks: [ObjectIdentifier: Track] = [:]
    private(set) var stepsDone = 0

    var held: [Int] { tracks.values.flatMap(\.texts.held).sorted() }

    func advance(_ runtime: LoomRuntime, _ type: Typesetter, isBusy: Bool) {
        var isFree = !isBusy
        let lists = runtime.lazyForEaches
        if !tracks.isEmpty {
            tracks = tracks.filter { _, track in lists.contains { $0 === track.list } }
        }
        for list in lists {
            guard let span = list.realizedSpan, let built = list.lazyRows, let scroll = Self.scroller(of: list) else { continue }
            let offsets = list.rowOffsets
            guard offsets.count == built.count, built.indices.contains(span.upperBound) else { continue }
            let track = tracks[ObjectIdentifier(list)] ?? Track(list)
            tracks[ObjectIdentifier(list)] = track
            let offset = scroll.kind == .hscroll ? scroll.scrollOffset.x : scroll.scrollOffset.y
            let moved = follow(offsets, built, span, offset, track)
            if span != track.span {
                track.span = span
                isFree = false
            }
            if moved != 0, moved != track.direction {
                track.texts.drop()
                track.direction = moved
            }
            guard track.direction != 0 else { continue }
            let viewport = scroll.kind == .hscroll ? scroll.frame.width : scroll.frame.height
            let perViewport = max(Self.fewestRows, Int(viewport / max(1, list.rowHeightEstimate)))
            let step = track.direction, edge = step > 0 ? span.upperBound : span.lowerBound
            let first = Self.row(at: offset, in: offsets)
            let far = first + step * perViewport * Self.viewportsAhead
            let last = min(max(far, 0), built.count - 1)
            let ahead = stride(from: edge + step, through: last, by: step).filter { built[$0] == nil }
            track.texts.keep(only: ahead.contains)
            track.texts.touch(type)
            guard moved != 0, isFree, built.indices.contains(first), let template = built[first] ?? built[edge] else { continue }
            for index in ahead {
                if !track.texts.holds(index) { track.texts.add(keys(index, of: list, like: template, runtime, type), as: index) }
                guard track.texts.run(index, budget: 1, type) > 0 else { continue }
                stepsDone += 1
                isFree = false
                break
            }
        }
    }

    private static func scroller(of list: Element) -> Element? {
        var node = list.layoutParent
        while let current = node, !current.kind.isScroll { node = current.layoutParent }
        return node
    }

    private static func row(at offset: CGFloat, in offsets: [CGFloat]) -> Int {
        var low = 0, high = offsets.count
        while low < high {
            let middle = (low + high) / 2
            if offsets[middle] <= offset { low = middle + 1 } else { high = middle }
        }
        return max(0, low - 1)
    }

    private func follow(_ offsets: [CGFloat], _ built: [Element?], _ span: ClosedRange<Int>, _ offset: CGFloat, _ track: Track) -> Int {
        var moved = 0
        if let mark = track.mark, let index = mark.locals.last?.asInt, built.indices.contains(index), built[index] === mark {
            let delta = offsets[index] - offset - track.place
            moved = delta < -0.5 ? 1 : delta > 0.5 ? -1 : 0
        }
        let middle = (span.lowerBound + span.upperBound) / 2
        if built.indices.contains(middle), let row = built[middle] {
            track.mark = row
            track.place = offsets[middle] - offset
        }
        return moved
    }

    private func keys(_ index: Int, of list: Element, like template: Element, _ runtime: LoomRuntime, _ type: Typesetter) -> [Typesetter.Key] {
        guard let source = runtime.rowTextSources(list, range: index..<index + 1), let locals = source.rows.first else { return [] }
        var keys: [Typesetter.Key] = []
        template.forEachDescendant { element in
            guard element.kind == .text, element.locals.count == template.locals.count, let known = element.textLayout as? ElementText else { return }
            let spans = runtime.spansExpr(of: element)
            guard let expr = spans ?? runtime.textExpr(of: element) else { return }
            let value = VM.eval(expr, slots: source.slots, locals: locals, env: runtime.environment, program: runtime.document.exprs)
            keys += known.widths.compactMap { type.key(element, showing: value, isSpans: spans != nil, width: $0) }
        }
        return keys
    }
}

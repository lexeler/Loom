import CLoomHost
import Foundation
import LoomCore

struct FieldSpeech {
    struct Box {
        let frame: CGRect
        let characters: [(x: Double, width: Double)]
    }

    let runs: LoomFieldTextRuns
    var boxes: [Box?] = []
    var selection: (anchor: LoomFieldTextRuns.Position, caret: LoomFieldTextRuns.Position)?

    func send() {
        for (index, run) in runs.runs.enumerated() {
            let box = boxes.indices.contains(index) ? boxes[index] : nil, frame = box?.frame ?? .zero
            let flags: UInt32 = (run.joinsPrevious ? 1 : 0) | (run.isBackwards ? 2 : 0) | (box == nil ? 0 : 4)
            loom_access_run(LoomAccessRun(x: Float(frame.minX), y: Float(frame.minY), w: Float(frame.width), h: Float(frame.height), flags: flags))
            var words = run.words[...]
            for (at, bytes) in run.characters.enumerated() {
                let startsWord = words.first.map(Int.init) == at, place = box?.characters[at]
                if startsWord { words.removeFirst() }
                loom_access_character(bytes, startsWord, Float(place?.x ?? 0), Float(place?.width ?? 0))
            }
        }
        guard let selection else { return }
        loom_access_selection(UInt32(selection.anchor.run), UInt32(selection.anchor.character), UInt32(selection.caret.run), UInt32(selection.caret.character))
    }

    func spots(_ choice: String) -> (anchor: FieldSpot, caret: FieldSpot)? {
        let numbers = choice.split(separator: " ").compactMap { Int($0) }
        func spot(_ at: Int) -> FieldSpot? {
            runs.offset(of: .init(run: numbers[at], character: numbers[at + 1])).map { FieldSpot(offset: $0.offset, line: $0.line) }
        }
        guard numbers.count == 4, let anchor = spot(0), let caret = spot(2) else { return nil }
        return (anchor, caret)
    }
}

extension Access {
    func fieldText(_ e: Element) -> FieldSpeech? {
        guard [.textField, .searchField, .tokenField].contains(e.kind), !Field.secret(e) else { return nil }
        let own = field?.element === e ? field : nil
        return FieldLayout(e, type, field: own, texts: texts).speech(for: own, placed: place(e))
    }
}

extension FieldLayout {
    func speech(for field: Field?, placed: Affine) -> FieldSpeech? {
        guard !edit.text.utf8.contains(0) else { return nil }
        let measures = field != nil && placed.isStraight, runs = runs(turned: measures && block.mirrored.contains(true))
        guard let field else { return FieldSpeech(runs: runs) }
        func position(_ offset: Int) -> LoomFieldTextRuns.Position {
            runs.position(of: offset, line: field.spot.flatMap { $0.offset == offset ? $0.line : nil })
        }
        return FieldSpeech(runs: runs, boxes: measures ? runs.runs.map { box($0, placed) } : [], selection: (position(field.edit.anchor), position(field.edit.caret)))
    }

    private func runs(turned: Bool) -> LoomFieldTextRuns {
        if let known = block.speech, known.turned == turned, known.text.utf8.elementsEqual(edit.text.utf8) { return known.runs }
        let starts = showsHint ? [0] : (0..<block.lines).map { max(0, block.start($0) - prefix) }
        let runs = LoomFieldTextRuns(edit.text, lineStarts: starts, isBackwards: !turned ? nil : { line, bytes in
            block.mirrored.indices.contains(line) && block.mirrored[line] && block.glyph(line, prefix + bytes.lowerBound).backwards
        })
        block.speech = (edit.text, turned, runs)
        return runs
    }

    private func box(_ run: LoomFieldTextRuns.Run, _ placed: Affine) -> FieldSpeech.Box? {
        guard block.baselines.indices.contains(run.line) else { return nil }
        let y = top + block.baselines[run.line] - block.ascent, height = block.ascent + block.descent, lead = lead(run.line)
        guard y < Double(area.maxY), y + height > Double(area.minY) else { return nil }
        let end = min(prefix + run.bytes.upperBound, block.end(run.line)), start = min(prefix + run.bytes.lowerBound, end)
        let edge = edit.text.isEmpty ? Double(caret(0).minX) - lead : block.x(run.line, start)
        func span(_ bytes: Range<Int>) -> ClosedRange<Double> {
            let parts = bytes.isEmpty ? [] : block.extents(run.line, bytes)
            return (parts.map(\.lowerBound).min() ?? edge)...(parts.map(\.upperBound).max() ?? edge)
        }
        let whole = span(start..<end)
        guard lead + whole.lowerBound <= Double(area.maxX), lead + whole.upperBound >= Double(area.minX) else { return nil }
        var byte = start
        let characters = run.characters.map { size -> (x: Double, width: Double) in
            defer { byte += Int(size) }
            guard byte < end else { return ((whole.upperBound - whole.lowerBound) * placed.a, 0) }
            let own = span(byte..<byte + Int(size))
            return ((run.isBackwards ? whole.upperBound - own.upperBound : own.lowerBound - whole.lowerBound) * placed.a, (own.upperBound - own.lowerBound) * placed.a)
        }
        return FieldSpeech.Box(frame: placed.bounds(CGRect(x: lead + whole.lowerBound, y: y, width: whole.upperBound - whole.lowerBound, height: height)), characters: characters)
    }
}

import Foundation
import LoomCore

final class Spoilers {
    private struct Attachment: Equatable {
        let range: NSRange
        let image: String?
        let emoji: String?
    }

    private struct Reveal {
        let link: ElementLink
        let text: LoomParsedSpans
        let since: Double
        var hasLeft = false

        func matches(_ next: LoomParsedSpans) -> Bool {
            if text == next { return true }
            guard text.string == next.string else { return false }
            let current = text.rich, replacement = next.rich
            return current.spoilers == replacement.spoilers
                && Spoilers.concealedAttachments(current) == Spoilers.concealedAttachments(replacement)
        }
    }

    static let duration = 0.2
    private var reveals: [ObjectIdentifier: Reveal] = [:]
    var time = 0.0

    private static func concealedAttachments(_ rich: LoomRichText) -> [Attachment] {
        rich.runs.compactMap { run in
            guard run.spoiler, run.image != nil || run.emoji != nil else { return nil }
            return Attachment(range: run.range, image: run.image, emoji: run.emoji)
        }
    }

    func reveal(_ e: Element) {
        let text = e.textRuns
        guard text.hasSpoiler else { return }
        reveals = reveals.filter { $0.value.link.element != nil }
        reveals[ObjectIdentifier(e)] = Reveal(link: e.link, text: text, since: time)
    }

    func reveals(_ e: Element) -> Bool { reveals[ObjectIdentifier(e)].map { !$0.hasLeft && $0.link === e.link && $0.matches(e.textRuns) } == true }

    func cover(outside root: Element) -> Bool {
        var changed = false
        for (id, reveal) in reveals where !reveal.hasLeft {
            if let e = reveal.link.element, reveal.matches(e.textRuns) {
                if sequence(first: e, next: \.parent).contains(where: { $0 === root }) { continue }
                reveals[id]?.hasLeft = true
            } else {
                reveals[id] = nil
            }
            changed = true
        }
        return changed
    }

    func forget(_ e: Element) {
        if !reveals.isEmpty { reveals.removeValue(forKey: ObjectIdentifier(e)) }
    }

    func shown(_ e: Element, _ text: LoomParsedSpans?, drawing: Bool) -> Double {
        let id = ObjectIdentifier(e)
        guard let reveal = reveals[id], reveal.link === e.link else { return 0 }
        guard let text, text.hasSpoiler, reveal.matches(text) else {
            if drawing { reveals.removeValue(forKey: id) }
            return 0
        }
        return max(0, min(1, (time - reveal.since) / Self.duration))
    }
}

struct Dust {
    struct Random {
        private var state: UInt64

        init(_ seed: Int, _ number: Int) {
            state = UInt64(bitPattern: Int64(seed)) &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(bitPattern: Int64(number)) &* 0xD1B5_4A32_D192_ED03
        }

        mutating func next() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
    }

    static let frame = 1.0 / 30
    private static let density = 0.35
    private static let most = 6000.0
    private static let speck = 10.0 / 9
    private static let reach = 10.0

    struct Patch {
        let rect: CGRect
        let bounds: CGRect
        let births: Double
        let seed: Int
        var from = -Double.infinity
        var until = Double.infinity

        func specks(at time: Double, _ draw: (_ x: Double, _ y: Double, _ side: Double, _ alpha: Double) -> Void) {
            let last = Int((min(time, until) * births).rounded(.down)), first = Int((max(time - 1, from) * births).rounded(.down)) + 1
            guard first <= last else { return }
            let place = Area(rect)
            for number in first...last {
                var random = Random(seed, number)
                let age = time - Double(number) / births
                let x = place.left + random.next() * place.width, y = place.top + random.next() * place.height
                let angle = random.next() * 2 * .pi, travel = (random.next() * 2 - 1) * Dust.reach * age
                let alpha = min(1, random.next() + 0.5 + Dust.glow(age))
                guard alpha > 0 else { continue }
                draw(x + cos(angle) * travel - Dust.speck / 2, y + sin(angle) * travel - Dust.speck / 2, Dust.speck, alpha)
            }
        }
    }

    let patches: [Patch]

    init(_ rects: [CGRect], on canvas: Canvas, in window: CGRect) {
        let rects = rects.filter { canvas.place.bounds($0).intersects(window) }.map { $0.insetBy(dx: 2, dy: 2) }.filter { !$0.isNull && $0.width > 0 && $0.height > 0 }
        let rate = min(Self.density, Self.most / max(1, rects.reduce(0) { $0 + Double($1.width * $1.height) }))
        patches = rects.enumerated().map { Patch(rect: $1, bounds: $1.insetBy(dx: -2, dy: -2), births: Double($1.width * $1.height) * rate, seed: $0 + 1) }
    }

    init(_ patches: [Patch], at time: Double, on canvas: Canvas, in window: CGRect) {
        self.patches = patches.filter { $0.until > time - 1 && canvas.place.bounds($0.rect).intersects(window) }
    }

    func paint(_ c: Canvas, _ ink: Ink, time: Double) {
        for patch in patches {
            var specks = Specks(c, ink, within: Area(patch.bounds))
            patch.specks(at: time) { specks.add(x: $0, y: $1, side: $2, $3) }
            specks.paint()
        }
    }

    static func glow(_ age: Double) -> Double {
        age < 0.25 ? 0 : age < 0.5 ? (age - 0.25) * 4 : 1 - (age - 0.5) * 4
    }
}

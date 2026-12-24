import Foundation

package struct TextMorphTiming: Equatable {
    package static let defaultDuration = 0.32

    package let duration: Double
    package let settle: Double
    package let fadeOut: Double
    package let fadeIn: Double
    package let lead: Double
    private let fades: Double

    package init(curve: LoomCurve?) {
        duration = min(0.6, max(0.15, curve?.duration ?? Self.defaultDuration))
        fades = max(duration, Self.defaultDuration)
        fadeOut = fades * 0.35
        fadeIn = fades * 0.55
        lead = fades * 0.3
        if let curve {
            if case .spring = curve.kind {
                settle = max(duration, curve.duration)
            } else {
                settle = curve.duration + curve.delay
            }
        } else {
            settle = duration
        }
    }

    package func step(lines: Int) -> Double {
        lines > 1 ? min(0.025, fades * 0.4 / Double(lines - 1)) : 0
    }
}

package struct TextMorphBandTiming: Equatable {
    package static let fadeOut = 0.14
    package static let fadeIn = 0.22
    package static let lead = 0.1

    package let count: Int
    package let step: Double

    package init(count: Int) {
        self.count = count
        step = count > 1 ? min(0.03, 0.3 / Double(count - 1)) : 0
    }

    package var end: Double { count > 0 ? Self.lead + Double(count - 1) * step + Self.fadeIn : 0 }
}

package struct TextMorphGlyph: Equatable {
    package let location: Int
    package let line: Int
    package let ink: CGPoint
    package let frame: CGRect
    package let cell: CGRect
    package let style: Int

    package init(location: Int, line: Int, ink: CGPoint, frame: CGRect, cell: CGRect, style: Int) {
        self.location = location
        self.line = line
        self.ink = ink
        self.frame = frame
        self.cell = cell
        self.style = style
    }

    fileprivate func looksLike(_ other: Self) -> Bool {
        style == other.style && abs(frame.width - other.frame.width) < 0.01 && abs(frame.height - other.frame.height) < 0.01
    }
}

package struct TextMorphGlyphPlan: Equatable {
    package struct Move: Equatable {
        package let old: Int
        package let new: Int
        package let from: CGPoint
        package let ghost: Ghost?
    }

    package struct Ghost: Equatable {
        package let from: CGPoint
        package let to: CGPoint
    }

    package struct Fade: Equatable {
        package let glyph: Int
        package let delay: Double
    }

    package let moves: [Move]
    package let removed: [Fade]
    package let inserted: [Fade]
    package let removalEnd: Double
    package let insertionEnd: Double

    package init(from old: [TextMorphGlyph], to new: [TextMorphGlyph], pairs: [Int: Int], sameInk: Bool, shift: CGPoint, timing: TextMorphTiming,
         lines: Int, firstLine: Int = 0) {
        var newAt: [Int: Int] = [:]
        newAt.reserveCapacity(new.count)
        for (j, glyph) in new.enumerated() where newAt[glyph.location] == nil { newAt[glyph.location] = j }
        let step = timing.step(lines: lines)
        var taken = [Bool](repeating: false, count: new.count)
        var moves: [Move] = [], removed: [Fade] = [], inserted: [Fade] = []
        for (i, glyph) in old.enumerated() {
            guard let location = pairs[glyph.location], let j = newAt[location], !taken[j] else {
                removed.append(Fade(glyph: i, delay: Double(max(0, glyph.line - firstLine)) * step))
                continue
            }
            taken[j] = true
            let target = new[j]
            let ghost = sameInk && glyph.looksLike(target) ? nil : Ghost(
                from: CGPoint(x: glyph.frame.midX + shift.x, y: glyph.frame.midY + shift.y),
                to: CGPoint(x: glyph.frame.midX + target.ink.x - glyph.ink.x, y: glyph.frame.midY + target.ink.y - glyph.ink.y)
            )
            moves.append(Move(old: i, new: j, from: CGPoint(x: target.frame.midX + glyph.ink.x - target.ink.x + shift.x,
                                                            y: target.frame.midY + glyph.ink.y - target.ink.y + shift.y), ghost: ghost))
        }
        var insertionEnd = 0.0
        for j in new.indices where !taken[j] {
            let delay = timing.lead + Double(max(0, new[j].line - firstLine)) * step
            inserted.append(Fade(glyph: j, delay: delay))
            insertionEnd = max(insertionEnd, delay + timing.fadeIn)
        }
        self.moves = moves
        self.removed = removed
        self.inserted = inserted
        self.insertionEnd = insertionEnd
        removalEnd = timing.fadeOut + Double(max(0, lines - 1)) * step
    }

    package static func editedLines(_ old: [TextMorphGlyph], _ new: [TextMorphGlyph]) -> (first: Int, count: Int) {
        var first = Int.max, last = 0
        for glyphs in [old, new] {
            for glyph in glyphs {
                first = min(first, glyph.line)
                last = max(last, glyph.line)
            }
        }
        return first <= last ? (first, last - first + 1) : (0, 1)
    }
}

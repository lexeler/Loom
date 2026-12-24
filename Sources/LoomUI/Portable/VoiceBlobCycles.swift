import Foundation
import LoomCore

struct VoiceBlobCycles {
    struct Run {
        let id: Int
        let outlines: [LoomVoiceBlobOutline]
        let begin: Double
        let duration: Double
        let continues: Bool

        var end: Double { begin + duration }
    }

    static let segments = 4

    private(set) var morph: LoomVoiceBlobMorph
    private(set) var id = 0

    init(_ config: LoomVoiceBlobConfig) { morph = LoomVoiceBlobMorph(config) }

    mutating func hear(_ level: CGFloat) { morph.hear(level) }

    mutating func resize(to size: CGSize) -> Bool {
        defer { morph.size = size }
        return morph.size != size
    }

    mutating func start(at now: Double, random: inout LoomVoiceBlobRandom) -> Run? {
        morph.start(at: now, random: &random) ? run(continues: false) : nil
    }

    mutating func finish(_ run: Int, random: inout LoomVoiceBlobRandom) -> Run? {
        guard run == id, morph.finishCycle(random: &random) else { return nil }
        return self.run(continues: true)
    }

    mutating func stop(at now: Double) -> LoomVoiceBlobOutline? {
        id += 1
        morph.stop(at: now)
        return morph.from.map(LoomVoiceBlobGeometry.outline)
    }

    private mutating func run(continues: Bool) -> Run? {
        id += 1
        guard let from = morph.from, let to = morph.to, let (begin, duration) = morph.cycle else { return nil }
        let outlines = (0 ... Self.segments).map { step in
            LoomVoiceBlobGeometry.outline(from: from, to: to, at: CGFloat(step) / CGFloat(Self.segments))
        }
        return Run(id: id, outlines: outlines, begin: begin, duration: duration, continues: continues)
    }
}

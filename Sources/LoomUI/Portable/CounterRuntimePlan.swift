import Foundation
import LoomCore
import LoomGeometry

public enum LoomCounterRuntimePlan {
    public static func shouldForceDigits(monospaced: Bool?) -> Bool {
        monospaced != true
    }

    public static func midpointY(baseline: CGFloat, capHeight: CGFloat) -> CGFloat {
        baseline - capHeight / 2
    }

    public static func morphHeight(ascender: CGFloat, descender: CGFloat) -> CGFloat {
        ascender - descender
    }

    public static func canReuseDigitSwap(previousBoxCount: Int, previousOffsetCount: Int, nextSegmentCount: Int) -> Bool {
        previousBoxCount == nextSegmentCount && previousOffsetCount == nextSegmentCount
    }

    static func swappedDigits(from old: [LoomCounterText.Segment], to next: [LoomCounterText.Segment]) -> [Int]? {
        guard old.count == next.count else { return nil }
        let changed = next.indices.filter { old[$0].text != next[$0].text }
        let digits = changed.allSatisfy { i in [old[i], next[i]].allSatisfy { $0.numeric && $0.text.utf8.count == 1 } }
        return changed.isEmpty || !digits ? nil : changed
    }

    public static func rtlAdvance(left: CGFloat, width: CGFloat) -> CGFloat {
        2 * left + width
    }
}

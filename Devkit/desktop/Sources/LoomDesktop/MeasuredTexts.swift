import LoomCore

extension Typesetter {
    var loomMeasuredTexts: LoomMeasuredTexts? { shaper.measuredTexts.current(generation) }
}

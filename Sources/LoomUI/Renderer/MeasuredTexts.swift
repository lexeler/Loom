import LoomCore

extension Typesetter {
    public var loomMeasuredTexts: LoomMeasuredTexts? { shaper.measuredTexts.current(generation) }
}

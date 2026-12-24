import LoomCore

extension LoomKeyframes {
    func limited(duration longest: Double, repeats most: Float) -> LoomKeyframes {
        var limited = self
        limited.duration = min(duration, longest)
        limited.delay = min(delay, longest)
        limited.repeatCount = min(repeatCount, most)
        return limited
    }
}

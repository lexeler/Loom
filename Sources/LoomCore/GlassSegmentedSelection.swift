struct GlassSegmentedSelection {
    private var applied: Int?
    private var released: Int?

    init(_ selected: Int?) {
        applied = selected
    }

    mutating func release(_ index: Int) { released = index }
    mutating func forgetRelease() { released = nil }

    mutating func follow(_ selected: Int, isPressed: Bool) -> (index: Int, animated: Bool)? {
        guard !isPressed else { return nil }
        defer {
            released = nil
            applied = selected
        }
        return selected != (released ?? applied) ? (selected, applied != nil) : nil
    }
}

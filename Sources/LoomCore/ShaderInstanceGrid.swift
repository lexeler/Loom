public struct LoomShaderInstanceGrid: Equatable, Sendable {
    public let columns: Int
    public let rows: Int

    public init?(columns: Int, rows: Int) {
        guard (1...256).contains(columns), (1...256).contains(rows) else { return nil }
        self.columns = columns
        self.rows = rows
    }

    public func rect(at index: Int) -> SIMD4<Float> {
        let x = index % columns, y = (index / columns) % rows
        let w = 1 / Float(columns), h = 1 / Float(rows)
        return SIMD4(Float(x) * w, Float(y) * h, w, h)
    }
}

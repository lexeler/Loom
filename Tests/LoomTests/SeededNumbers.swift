struct SeededNumbers {
    var state: UInt64
    mutating func callAsFunction(_ limit: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Int(state >> 33) % limit
    }
    mutating func pick<T>(_ values: [T]) -> T { values[self(values.count)] }
}

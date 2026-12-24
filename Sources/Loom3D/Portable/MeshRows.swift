struct MeshRows {
    var open: [UInt64]
    let width: Int

    init(width: Int, height: Int, open row: UInt64 = 0) {
        self.width = width
        open = Array(repeating: row, count: height)
    }

    @inline(__always)
    mutating func merge(_ same: (Int, Int) -> Bool, visit: (_ i: Int, _ j: Int, _ w: Int, _ h: Int) -> Void) {
        for j in 0..<open.count {
            while open[j] != 0 {
                let i = open[j].trailingZeroBitCount, start = j * width + i
                let length = (~(open[j] >> UInt64(i))).trailingZeroBitCount
                var w = 1, h = 1
                while w < length && same(start + w, start) { w += 1 }
                let run = (UInt64.max >> UInt64(64 - w)) << UInt64(i)
                open[j] &= ~run
                while j + h < open.count && open[j + h] & run == run {
                    let other = start + h * width
                    guard (other..<other + w).allSatisfy({ same($0, start) }) else { break }
                    open[j + h] &= ~run
                    h += 1
                }
                visit(i, j, w, h)
            }
        }
    }
}

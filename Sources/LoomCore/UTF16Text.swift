extension String {
    init(utf16Units units: ArraySlice<UInt16>) {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(units.count)
        var index = units.startIndex
        while index < units.endIndex {
            let unit = units[index]
            index += 1
            if unit < 0x80 {
                bytes.append(UInt8(truncatingIfNeeded: unit))
                continue
            }
            var scalar = Unicode.Scalar(unit) ?? "\u{FFFD}"
            if UTF16.isLeadSurrogate(unit), index < units.endIndex, UTF16.isTrailSurrogate(units[index]) {
                scalar = UTF16.decode(UTF16.EncodedScalar([unit, units[index]]))
                index += 1
            }
            bytes.append(contentsOf: UTF8.encode(scalar)!)
        }
        self.init(decoding: bytes, as: UTF8.self)
    }
}

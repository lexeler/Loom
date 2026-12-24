import Foundation

struct TiledCellLists {
    private static let step = 64

    private(set) var text: Data
    private var lists: [String: [UInt32]] = [:]

    init(_ source: Data) {
        text = source
        let isUTF8 = !source.prefix(4).contains { $0 == 0 || $0 >= 0xFE }
        guard isUTF8 else { return }
        let bytes = [UInt8](source)
        let mark = UInt64.random(in: 0 ... .max)
        var rest = Data()
        var copied = 0
        var at = Self.step
        while at < bytes.count {
            if Self.isListed(bytes[at]) {
                let start = bytes[..<at].lastIndex { !Self.isListed($0) }.map { $0 + 1 } ?? 0
                let end = bytes[at...].firstIndex { !Self.isListed($0) } ?? bytes.count
                if bytes[end...].first == UInt8(ascii: "]"), Self.isData(bytes, before: start), let list = Self.cells(bytes[start..<end]) {
                    let name = "\(mark).\(lists.count)"
                    lists[name] = list
                    rest.append(contentsOf: bytes[copied..<start])
                    rest.append(contentsOf: "\"\(name)\"".utf8)
                    copied = end
                }
                at = end
            }
            at += Self.step
        }
        guard !lists.isEmpty else { return }
        rest.append(contentsOf: bytes[copied...])
        text = rest
    }

    func list(_ value: Any) -> [UInt32]? {
        guard !lists.isEmpty, let entries = value as? [Any], entries.count == 1, let name = entries[0] as? String else { return nil }
        return lists[name]
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 32 || byte == 10 || byte == 13 || byte == 9
    }

    private static func isListed(_ byte: UInt8) -> Bool {
        byte &- 48 < 10 || byte == UInt8(ascii: ",") || isSpace(byte)
    }

    private static func isData(_ bytes: [UInt8], before start: Int) -> Bool {
        var end = start
        for part in ["[", ":", "\"data\""] {
            while end > 0, isSpace(bytes[end - 1]) { end -= 1 }
            guard bytes[..<end].suffix(part.utf8.count).elementsEqual(part.utf8) else { return false }
            end -= part.utf8.count
        }
        return true
    }

    private static func cells(_ bytes: ArraySlice<UInt8>) -> [UInt32]? {
        let comma = UInt8(ascii: ",")
        var cells: [UInt32] = []
        cells.reserveCapacity(bytes.reduce(1) { $1 == comma ? $0 &+ 1 : $0 })
        var value: UInt64 = 0
        var digits = 0
        var ended = false
        for byte in bytes {
            let digit = byte &- 48
            if digit < 10 {
                guard !ended, digits < 10, digits == 0 || value > 0 else { return nil }
                value = value &* 10 &+ UInt64(digit)
                digits &+= 1
            } else if byte == comma {
                guard digits > 0, value <= UInt32.max else { return nil }
                cells.append(UInt32(value))
                (value, digits, ended) = (0, 0, false)
            } else {
                ended = digits > 0
            }
        }
        guard digits > 0, value <= UInt32.max else { return nil }
        cells.append(UInt32(value))
        return cells
    }
}

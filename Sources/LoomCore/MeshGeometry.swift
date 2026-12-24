import Foundation

public struct LoomMeshGeometry: Equatable {
    public static let maxValues = 196_608 * 4
    public static let maxCoordinate: Float = 1e6
    static let prefix = "loom.mesh1:"
    static let absent = UInt32.max

    public var positions: [Float]
    public var normals: [Float]?
    public var colors: [Float]?
    public var indices: [Int]?

    public init?(_ value: Value) {
        switch value {
        case let .record(r):
            guard let positions = Self.floats(r["positions"]) else { return nil }
            self.positions = positions
            normals = Self.floats(r["normals"])
            colors = Self.floats(r["colors"])
            if let list = r["indices"]?.asList {
                guard list.count <= Self.maxValues else { return nil }
                var out: [Int] = []
                out.reserveCapacity(list.count)
                for item in list {
                    guard let i = item.asInt, i >= 0, i < Int(Self.absent) else { return nil }
                    out.append(i)
                }
                indices = out
            } else {
                indices = nil
            }
        case let .string(text):
            guard text.hasPrefix(Self.prefix), let data = Data(base64Encoded: String(text.dropFirst(Self.prefix.count))) else { return nil }
            let bytes = [UInt8](data)
            guard bytes.count >= 16, bytes.count % 4 == 0 else { return nil }
            func word(_ i: Int) -> UInt32 {
                let o = i * 4
                return UInt32(bytes[o]) | UInt32(bytes[o + 1]) << 8 | UInt32(bytes[o + 2]) << 16 | UInt32(bytes[o + 3]) << 24
            }
            var counts: [Int?] = []
            var total = 0
            for i in 0 ..< 4 {
                let n = word(i)
                guard n == Self.absent || n <= UInt32(Self.maxValues) else { return nil }
                counts.append(n == Self.absent ? nil : Int(n))
                total += n == Self.absent ? 0 : Int(n)
            }
            guard let positionCount = counts[0], bytes.count == 16 + total * 4 else { return nil }
            var cursor = 4
            func floats(_ count: Int?) -> [Float]? {
                guard let count else { return nil }
                var out: [Float] = []
                out.reserveCapacity(count)
                for _ in 0 ..< count {
                    out.append(Float(bitPattern: word(cursor)))
                    cursor += 1
                }
                return out
            }
            guard let positions = floats(positionCount) else { return nil }
            self.positions = positions
            normals = floats(counts[1])
            colors = floats(counts[2])
            if let count = counts[3] {
                var out: [Int] = []
                out.reserveCapacity(count)
                for _ in 0 ..< count {
                    out.append(Int(word(cursor)))
                    cursor += 1
                }
                indices = out
            } else {
                indices = nil
            }
            let values = positions + (normals ?? []) + (colors ?? [])
            guard values.allSatisfy({ $0.isFinite && abs($0) <= Self.maxCoordinate }) else { return nil }
        default:
            return nil
        }
    }

    public var packed: String {
        var bytes: [UInt8] = []
        func put(_ w: UInt32) {
            bytes.append(UInt8(w & 0xFF))
            bytes.append(UInt8(w >> 8 & 0xFF))
            bytes.append(UInt8(w >> 16 & 0xFF))
            bytes.append(UInt8(w >> 24))
        }
        put(UInt32(positions.count))
        put(normals.map { UInt32($0.count) } ?? Self.absent)
        put(colors.map { UInt32($0.count) } ?? Self.absent)
        put(indices.map { UInt32($0.count) } ?? Self.absent)
        for list in [positions, normals ?? [], colors ?? []] {
            for f in list { put(f.bitPattern) }
        }
        for i in indices ?? [] { put(UInt32(i)) }
        return Self.prefix + Data(bytes).base64EncodedString()
    }

    private static func floats(_ value: Value?) -> [Float]? {
        guard let list = value?.asList, list.count <= maxValues else { return nil }
        var out: [Float] = []
        out.reserveCapacity(list.count)
        for item in list {
            guard let d = item.asDouble, d.isFinite, abs(d) <= Double(maxCoordinate) else { return nil }
            out.append(Float(d))
        }
        return out
    }
}

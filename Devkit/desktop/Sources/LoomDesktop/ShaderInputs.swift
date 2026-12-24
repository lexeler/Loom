import CLoomHost
import Foundation
import LoomCore

struct ShaderInput: Equatable {
    enum Source: Hashable {
        case asset(String)
        case noise(UInt32, Int, Int)
        case values([Float], Int, Int)

        var isMade: Bool {
            if case .asset = self { return false }
            return true
        }
    }

    static let mostSide = 2048
    static let mostPixels = 1_048_576
    private static let wraps = ["clamp", "repeat", "mirror", "zero"]

    let source: Source?
    let wrap: UInt32
    let linear: Bool

    private init?(_ value: Value) {
        guard case let .record(fields) = value, let wrap = Self.wraps.firstIndex(of: fields["wrap"]?.asString ?? "clamp") else { return nil }
        let filter = fields["filter"]?.asString ?? "linear"
        guard ["linear", "nearest", "trilinear"].contains(filter) else { return nil }
        func side(_ name: String) -> Int { fields[name]?.asDouble.flatMap(Int.init(exactly:)) ?? 0 }
        let width = side("width"), height = side("height"), fits = ShaderInput.accepts(width, height)
        self.wrap = UInt32(wrap)
        linear = filter != "nearest" && fields["values"] == nil
        if let list = fields["values"]?.asList {
            let numbers = list.compactMap(\.asFiniteFloat)
            guard fits, list.count <= 65_536, numbers.count == list.count, list.count == width * height else { return nil }
            source = .values(numbers, width, height)
        } else if let seed = fields["noise"] {
            guard fits, let seed = seed.asDouble.flatMap(UInt32.init(exactly:)) else { return nil }
            source = .noise(seed, width, height)
        } else {
            source = fields["asset"]?.asString.map(Source.asset)
        }
    }

    static func accepts(_ width: Int, _ height: Int) -> Bool {
        (1...mostSide).contains(width) && (1...mostSide).contains(height) && width * height <= mostPixels
    }

    static func list(_ value: Value) -> [ShaderInput] {
        guard let items = value.asList, items.count <= 2 else { return [] }
        let inputs = items.compactMap(ShaderInput.init)
        return inputs.count == items.count ? inputs : []
    }
}

struct BoundInput: Equatable {
    let texture: UInt32
    let wrap: UInt32
    let linear: Bool
}

final class ShaderTextures {
    private enum Key: Hashable {
        case made(Int)
        case image(UInt32, UInt32)
    }

    private struct Parsed {
        let value: Value
        let inputs: [(input: ShaderInput, number: Int)]
        var last: [Key?]
        var turn: Int
    }

    private var parsed: [ObjectIdentifier: Parsed] = [:]
    private var numbers: [ShaderInput.Source: Int] = [:]
    private var count = 0
    private var held: [Key: (texture: UInt32, turn: Int)] = [:]
    private var refused: [Key: (turn: Int, closed: Int)] = [:]
    private static var closed = 0
    private(set) var opened = 0
    private(set) var movesPictures = false
    var openCount: Int { held.count }

    func bind(_ value: Value, for e: Element, size: CGSize, magnitude: Double = 1, in painter: Painter) -> [BoundInput] {
        movesPictures = false
        guard value != .null, painter.trusted else { return [] }
        let id = ObjectIdentifier(e)
        var known: Parsed
        if let found = parsed[id], found.value == value {
            known = found
        } else {
            let inputs = ShaderInput.list(value).map { ($0, number(of: $0.source)) }
            known = Parsed(value: value, inputs: inputs, last: Array(repeating: nil, count: inputs.count), turn: painter.turn)
        }
        known.turn = painter.turn
        let bound = known.inputs.enumerated().map { slot, made in
            BoundInput(texture: texture(made.input, made.number, size, magnitude, painter, last: &known.last[slot]), wrap: made.input.wrap, linear: made.input.linear)
        }
        parsed[id] = known
        return bound
    }

    private func number(of source: ShaderInput.Source?) -> Int {
        guard let source, source.isMade else { return 0 }
        if let known = numbers[source] { return known }
        count += 1
        numbers[source] = count
        return count
    }

    private func texture(_ input: ShaderInput, _ number: Int, _ size: CGSize, _ magnitude: Double, _ painter: Painter, last: inout Key?) -> UInt32 {
        switch input.source {
        case nil: return 0
        case let .values(numbers, width, height): return keep(.made(number), painter.turn) { load(numbers, width, height) }
        case let .noise(seed, width, height): return keep(.made(number), painter.turn) { load(Self.noise(seed, width * height), width, height) }
        case let .asset(name):
            let wanted = Self.request(size, magnitude), host = painter.images.host?(name, wanted)
            if let next = host?.next { painter.pace(next) }
            guard let image = host?.id ?? painter.images.picture(name) else {
                painter.spoil()
                return 0
            }
            _ = loom_image_keep(image)
            painter.recordPicture(image, hosted: host.map { _ in (name, wanted) })
            if host?.next != nil || loom_image_frame_count(image) > 1 { movesPictures = true }
            let key = Key.image(image, loom_image_stamp(image))
            var isRead = true
            let texture = keep(key, painter.turn) {
                let width = Int(loom_image_width(image)), height = Int(loom_image_height(image))
                isRead = width > 0 && height > 0
                guard isRead else { return nil }
                guard ShaderInput.accepts(width, height) else { return 0 }
                var bgra = [UInt8](repeating: 0, count: width * height * 4)
                isRead = loom_image_copy(image, &bgra, bgra.count)
                guard isRead else { return nil }
                let made = loom_texture_load(UInt32(width), UInt32(height), bgra, bgra.count, [], 0)
                HDump.texture(made, width, height, bgra, [])
                return made
            }
            if !isRead {
                painter.spoil()
                if let last, let old = held[last]?.texture {
                    held[last]?.turn = painter.turn
                    return old
                }
            }
            last = texture > 0 ? key : nil
            return texture
        }
    }

    static func request(_ size: CGSize, _ magnitude: Double) -> CGSize {
        let width = max(1, (Double(size.width) * magnitude).rounded(.up)), height = max(1, (Double(size.height) * magnitude).rounded(.up))
        let fit = min(1, Double(ShaderInput.mostPixels - 4096) / (width * height)).squareRoot(), side = min(1, Double(ShaderInput.mostSide) / max(width, height))
        return CGSize(width: Double(size.width) * min(fit, side), height: Double(size.height) * min(fit, side))
    }

    private func load(_ numbers: [Float], _ width: Int, _ height: Int) -> UInt32 {
        let made = loom_texture_load(UInt32(width), UInt32(height), [], 0, numbers, numbers.count)
        HDump.texture(made, width, height, [], numbers)
        return made
    }

    private func keep(_ key: Key, _ turn: Int, _ make: () -> UInt32?) -> UInt32 {
        if let known = held[key]?.texture {
            held[key]?.turn = turn
            return known
        }
        if refused[key]?.closed == Self.closed {
            refused[key]?.turn = turn
            return 0
        }
        refused[key] = nil
        guard var texture = make() else { return 0 }
        opened += 1
        if texture == 0, close(before: turn - 1) { texture = make() ?? 0 }
        if texture > 0 { held[key] = (texture, turn) } else { refused[key] = (turn, Self.closed) }
        return texture
    }

    private func close(before turn: Int) -> Bool {
        let old = held.filter { $0.value.turn < turn }
        for (key, entry) in old {
            loom_texture_close(entry.texture)
            held[key] = nil
        }
        Self.closed += old.count
        return !old.isEmpty
    }

    private static func noise(_ seed: UInt32, _ count: Int) -> [Float] {
        var state = seed
        return (0..<count).map { _ in
            state = state &* 1664525 &+ 1013904223
            return Float(state >> 24) / 255
        }
    }

    func finish(turn: Int) -> Bool {
        guard !parsed.isEmpty || !held.isEmpty else { return false }
        let oldest = turn - PortableFills.keptTurns
        if parsed.values.contains(where: { $0.turn < oldest }) { parsed = parsed.filter { $0.value.turn >= oldest } }
        let used = Set(parsed.values.flatMap { $0.inputs.map(\.number) })
        if numbers.count > used.count { numbers = numbers.filter { used.contains($0.value) } }
        refused = refused.filter { $0.value.turn >= turn }
        return close(before: refused.isEmpty ? oldest : turn) && !refused.isEmpty
    }

    deinit { held.values.forEach { loom_texture_close($0.texture) } }
}

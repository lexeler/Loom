import CLoomBridge
import Foundation
import LoomBridge
import LoomModelPayload

public enum GLTFError: Error, Equatable {
    case notGLTF
    case malformed(String)
    case limitExceeded(String)
    case unsupported(String)
}

public struct GLTFImportOptions {
    public var limits: ModelPreviewLimits
    public var maxJSONBytes: Int
    public var maxJSONDepth: Int
    public var maxNodes: Int
    public var maxAccessors: Int
    public var maxBufferViews: Int
    public var maxBuffers: Int
    public var maxImages: Int
    public var maxAnimations: Int
    public var maxChannels: Int
    public var maxNodeDepth: Int
    public var maxMorphTargets: Int
    public var maxMorphBytes: Int
    public var maxBufferBytes: Int
    public var maxImageBytes: Int
    public var maxSourceImagePixels: Int
    public var maxReadComponents: Int
    public var resolveURI: ((String) -> Data?)?

    public init(limits: ModelPreviewLimits, resolveURI: ((String) -> Data?)? = nil) {
        self.limits = limits
        let file = Int(clamping: limits.maxFileSize)
        maxJSONBytes = min(16 << 20, max(4096, file))
        maxJSONDepth = 48
        maxNodes = min(65_536, max(1024, limits.maxMeshes * 8))
        maxAccessors = min(65_536, max(1024, limits.maxMeshes * 16))
        maxBufferViews = maxAccessors
        maxBuffers = 64
        maxImages = max(8, limits.maxTextures * 4)
        maxAnimations = max(1, limits.maxAnimationClips)
        maxChannels = min(65_536, max(256, limits.maxJoints * limits.maxAnimationClips * 3))
        maxNodeDepth = 256
        maxMorphTargets = ModelPreviewPayload.maxMorphTargets
        maxMorphBytes = limits.maxPayloadBytes / 2
        maxBufferBytes = max(4096, file * 2)
        maxImageBytes = max(4096, file)
        maxSourceImagePixels = 64 << 20
        maxReadComponents = max(1 << 16, limits.maxPayloadBytes)
        self.resolveURI = resolveURI
    }

    public static let standard = GLTFImportOptions(limits: .standard)
    public static let plugin = GLTFImportOptions(limits: .plugin)
    public static let untrusted = GLTFImportOptions(limits: .untrusted)

    var words: [UInt64] {
        [UInt64(clamping: limits.maxFileSize), UInt64(clamping: limits.maxMeshes), UInt64(clamping: limits.maxMaterials),
         UInt64(clamping: limits.maxTextures), UInt64(clamping: limits.maxVertices), UInt64(clamping: limits.maxTriangles),
         UInt64(clamping: limits.maxTextureDimension), UInt64(clamping: limits.maxTextureBytes), UInt64(clamping: limits.maxPayloadBytes),
         UInt64(clamping: limits.maxJoints), UInt64(clamping: limits.maxAnimationClips), UInt64(clamping: limits.maxKeyframesPerTrack),
         UInt64(clamping: limits.maxTotalKeyframes), UInt64(clamping: limits.maxEventsPerClip), UInt64(clamping: limits.maxNameBytes),
         UInt64(limits.maxAnimationDuration.bitPattern),
         UInt64(clamping: maxJSONBytes), UInt64(clamping: min(maxJSONDepth, 128)), UInt64(clamping: maxNodes), UInt64(clamping: maxAccessors),
         UInt64(clamping: maxBufferViews), UInt64(clamping: maxBuffers), UInt64(clamping: maxImages), UInt64(clamping: maxAnimations),
         UInt64(clamping: maxChannels), UInt64(clamping: maxNodeDepth), UInt64(clamping: maxMorphTargets), UInt64(clamping: maxMorphBytes),
         UInt64(clamping: maxBufferBytes), UInt64(clamping: maxImageBytes), UInt64(clamping: maxSourceImagePixels),
         UInt64(clamping: maxReadComponents), resolveURI == nil ? 0 : 1]
    }
}

public enum GLTFImporter {
    public static let glbMagic: UInt32 = 0x4654_6C67

    public static func isGLB(_ data: Data) -> Bool {
        data.count >= 12 && data.prefix(4).elementsEqual([0x67, 0x6C, 0x54, 0x46])
    }

    public static func looksLikeJSON(_ data: Data) -> Bool {
        var i = data.startIndex
        if data.count >= 3, data[i] == 0xEF, data[i + 1] == 0xBB, data[i + 2] == 0xBF { i += 3 }
        while i < data.endIndex {
            let b = data[i]
            if b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D { i += 1; continue }
            return b == 0x7B
        }
        return false
    }

    public static func payload(from data: Data, options: GLTFImportOptions = .standard) throws -> ModelPreviewPayload {
        var buffer = GLTFReadBuffer.shared.take()
        defer { GLTFReadBuffer.shared.give(buffer) }
        var length = try read(data, options: options, apart: true, into: &buffer)
        let blocks = GLTFBlocks(try LoomBridgeObject(LoomBridgeAnswer(id: number(buffer[(length - 8)..<length]), length: 0, state: LOOM_BRIDGE_DONE)))
        length -= 8
        let count = Int(number(buffer[(length - 4)..<length]))
        let pictures = try LoomBridgeObject(LoomBridgeAnswer(id: number(buffer[(length - 12)..<(length - 4)]), length: count, state: LOOM_BRIDGE_DONE))
        length -= 12
        let sides = buffer[(length - 8 * count)..<length].map { $0 }
        length -= 8 * count
        do {
            let head = Data(buffer[..<length])
            if buffer.count > GLTFReadBuffer.largestKept { buffer = [] }
            var payload = try ModelPreviewPayload.decode(head, limits: options.limits, blocks: blocks)
            if count > 0 {
                payload.textures = try (0..<count).map { i in
                    let pixels = try pictures.use { try loom_gltf_picture($0, i).bytes() }
                    return .init(width: Int(number(sides[(8 * i)..<(8 * i + 4)])), height: Int(number(sides[(8 * i + 4)..<(8 * i + 8)])), pixels: Data(pixels))
                }
                try payload.validate(limits: options.limits)
            }
            return payload
        } catch ModelPreviewPayloadError.limitExceeded {
            throw GLTFError.limitExceeded("model exceeds the payload limits")
        } catch ModelPreviewPayloadError.empty {
            throw GLTFError.malformed("model has no triangle meshes")
        } catch {
            throw GLTFError.malformed("model does not form a valid payload")
        }
    }

    public static func encodedPayload(from data: Data, options: GLTFImportOptions = .standard) throws -> Data {
        var buffer = GLTFReadBuffer.shared.take()
        defer { GLTFReadBuffer.shared.give(buffer) }
        let length = try read(data, options: options, apart: false, into: &buffer)
        let count = Int(number(buffer[(length - 16)..<(length - 8)]))
        let kept = try LoomBridgeObject(LoomBridgeAnswer(id: number(buffer[(length - 8)..<length]), length: 0, state: LOOM_BRIDGE_DONE))
        var packed = Data(capacity: count)
        var part = [UInt8](repeating: 0, count: min(count, 1 << 20))
        while packed.count < count {
            if count - packed.count < part.count { part.removeLast(part.count - (count - packed.count)) }
            guard kept.use({ loom_gltf_range($0, packed.count, &part, part.count) }) else { throw GLTFError.malformed("model cannot be read") }
            packed.append(contentsOf: part)
        }
        return packed
    }

    private static func read(_ data: Data, options: GLTFImportOptions, apart: Bool, into buffer: inout [UInt8]) throws -> Int {
        guard Int64(data.count) <= options.limits.maxFileSize else {
            throw GLTFError.limitExceeded("file is larger than \(options.limits.maxFileSize) bytes")
        }
        var model = [UInt8](data)
        var words = options.words
        words[words.count - 1] |= apart ? 2 : 4
        var files: [UInt8] = []
        var given: Set<[UInt8]> = []
        while true {
            let count = try answer(&model, words: words, files: files, isLast: options.resolveURI == nil, into: &buffer)
            let tag = buffer[count - 1]
            if tag == 0 {
                let end = count - 9
                let start = end - Int(number(buffer[end..<(end + 8)]))
                for name in names(buffer[start..<end]) { _ = options.resolveURI?(name) }
                return start
            }
            let text = tag < 5 ? String(decoding: buffer[..<(count - 1)], as: UTF8.self) : ""
            switch tag {
            case 1: throw GLTFError.notGLTF
            case 2: throw GLTFError.malformed(text)
            case 3: throw GLTFError.limitExceeded(text)
            case 4: throw GLTFError.unsupported(text)
            default: try load(buffer[..<(count - 1)], with: options, into: &files, given: &given)
            }
        }
    }

    private static func number(_ bytes: ArraySlice<UInt8>) -> UInt64 {
        bytes.reversed().reduce(0) { $0 << 8 | UInt64($1) }
    }

    private static func names(_ listed: ArraySlice<UInt8>) -> [String] {
        var rest = listed, names: [String] = []
        while rest.count >= 8 {
            let length = Int(number(rest.prefix(8)))
            names.append(String(decoding: rest.dropFirst(8).prefix(length), as: UTF8.self))
            rest = rest.dropFirst(8 + length)
        }
        return names
    }

    static func load(_ listed: ArraySlice<UInt8>, with options: GLTFImportOptions, into files: inout [UInt8], given: inout Set<[UInt8]>) throws {
        let largest = max(options.maxBufferBytes, options.maxImageBytes)
        guard names(listed).contains(where: { !given.contains([UInt8]($0.utf8)) }) else { throw GLTFError.malformed("model cannot be read") }
        for name in names(listed) {
            given.insert([UInt8](name.utf8))
            let found = options.resolveURI?(name)
            guard found.map({ $0.count <= largest }) ?? true else {
                throw GLTFError.limitExceeded("external resource is larger than \(largest) bytes")
            }
            append(UInt64(name.utf8.count), to: &files)
            files.append(contentsOf: name.utf8)
            files.append(found == nil ? 0 : 1)
            append(UInt64(found?.count ?? 0), to: &files)
            if let found { files.append(contentsOf: found) }
            if found == nil, !name.contains("%") { break }
        }
    }

    private static func answer(_ model: inout [UInt8], words: [UInt64], files: [UInt8], isLast: Bool, into buffer: inout [UInt8]) throws -> Int {
        let answer = loom_gltf_read(model, model.count, words, words.count, files, files.count)
        if isLast { model = [] }
        guard answer.state == LOOM_BRIDGE_DONE, let kept = try? LoomBridgeObject(answer), answer.length > 0 else {
            throw GLTFError.malformed("model cannot be read")
        }
        let count = answer.length
        if buffer.count < count {
            buffer = []
            buffer = [UInt8](repeating: 0, count: count)
        }
        guard kept.use({ loom_bridge_read($0, &buffer, count) }) else { throw GLTFError.malformed("model cannot be read") }
        return count
    }

    private static func append(_ value: UInt64, to bytes: inout [UInt8]) {
        for shift in stride(from: 0, to: 64, by: 8) { bytes.append(UInt8(truncatingIfNeeded: value >> shift)) }
    }
}

private final class GLTFBlocks: ModelPreviewBlocks {
    private let kept: LoomBridgeObject
    private var next = 0

    init(_ kept: LoomBridgeObject) {
        self.kept = kept
    }

    func floats(_ count: Int) throws -> [Float] {
        var values = [Float](repeating: 0, count: count)
        guard kept.use({ loom_gltf_floats($0, next, &values, count) }) else { throw ModelPreviewPayloadError.malformed }
        next += 1
        return values
    }

    func indices(_ count: Int) throws -> [UInt32] {
        var values = [UInt32](repeating: 0, count: count)
        guard kept.use({ loom_gltf_indices($0, next, &values, count) }) else { throw ModelPreviewPayloadError.malformed }
        next += 1
        return values
    }

    func joints(_ count: Int) throws -> [UInt16] {
        var values = [UInt16](repeating: 0, count: count)
        guard kept.use({ loom_gltf_joints($0, next, &values, count) }) else { throw ModelPreviewPayloadError.malformed }
        next += 1
        return values
    }

    func colors(_ count: Int) throws -> [UInt8] {
        var values = [UInt8](repeating: 0, count: count)
        guard kept.use({ loom_gltf_colors($0, next, &values, count) }) else { throw ModelPreviewPayloadError.malformed }
        next += 1
        return values
    }
}

private final class GLTFReadBuffer: @unchecked Sendable {
    static let shared = GLTFReadBuffer()
    static let largestKept = 16 << 20
    private let lock = NSLock()
    private var buffer: [UInt8] = []

    func take() -> [UInt8] {
        lock.lock()
        defer { lock.unlock() }
        defer { buffer = [] }
        return buffer
    }

    func give(_ returned: [UInt8]) {
        guard returned.count <= Self.largestKept else { return }
        lock.lock()
        defer { lock.unlock() }
        if returned.count > buffer.count { buffer = returned }
    }
}

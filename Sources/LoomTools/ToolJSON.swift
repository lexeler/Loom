import Foundation
import LoomAssetClient
import LoomAssetWire
import LoomCore

enum LoomToolJSON {
    static func read(_ url: URL) throws -> Value {
        let limits = LoomAssetValuePayload.Limits.pluginMetadata
        let bytes = try LoomPortableJSON.readBytes(url, limit: limits.inputBytes)
        guard let value = LoomJSON.decodeUTF8(bytes, maxBytes: limits.inputBytes, maxNodes: limits.nodes, maxDepth: limits.depth) else {
            throw LoomToolError("Invalid JSON")
        }
        return value
    }

    static func decode<T: Decodable>(_ type: T.Type, file: URL) throws -> T {
        guard let value = LoomAssetValue(try read(file), limits: .pluginMetadata) else {
            throw LoomToolError("Invalid metadata")
        }
        return try LoomAssetMetadataDecoder.decode(type, from: value)
    }
}

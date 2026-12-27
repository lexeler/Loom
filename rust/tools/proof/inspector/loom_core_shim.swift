import Foundation

// A stand-in for the one function of LoomCore that the inspector protocol uses. The real
// reader of LoomCore calls into the Rust bridge, which can't be linked here, so the shim
// reads with Foundation. Both servers are sent requests that every JSON reader agrees on.
public enum LoomJSON {
    public struct Decoded {
        public let json: Any
    }

    public static func decodeUTF8(_ bytes: Data, maxBytes: Int, maxNodes: Int, maxDepth: Int = 24, uniqueKeys: Bool = false, strict: Bool = false) -> Decoded? {
        guard bytes.count <= maxBytes else { return nil }
        var data = bytes
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data.removeFirst(3) }
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        return Decoded(json: object)
    }
}

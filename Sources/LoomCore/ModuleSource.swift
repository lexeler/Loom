public struct LoomModuleSource {
    public let id: String
    public let text: String
    public let bytes: [UInt8]?

    public init(id: String, text: String, bytes: [UInt8]? = nil) {
        self.id = id
        self.text = text
        self.bytes = bytes
    }
}

public typealias LoomModuleResolver = (_ path: String, _ importer: String?) throws -> LoomModuleSource

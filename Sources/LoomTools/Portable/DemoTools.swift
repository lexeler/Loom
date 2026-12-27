import Foundation
import LoomCore

#if !LOOM_PORTABLE
public struct LoomDemoStore {
    public var read: () -> [String: Value]
    public var write: (String, Value?) throws -> Void

    public init(read: @escaping () -> [String: Value], write: @escaping (String, Value?) throws -> Void) {
        self.read = read
        self.write = write
    }
}

public struct LoomDemoTools {
    public var initialTool: LoomDemoTool = .properties
    public var store: LoomDemoStore?
    public var agent: (() -> LoomAgentTools?)?
    public var sourceLimits: ((String) -> String?)?
    public var localized: ((String, Locale) -> String?)?
}
#endif

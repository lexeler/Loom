public struct LoomToolError: Error, CustomStringConvertible {
    public let description: String
    package init(_ description: String) { self.description = description }
}

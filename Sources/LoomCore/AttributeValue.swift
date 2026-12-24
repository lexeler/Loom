import Foundation

public class LoomAttributeValue: NSObject {
    #if !canImport(ObjectiveC)
    public let foundationTypeBits: UInt = 1 << 8
    #endif
}

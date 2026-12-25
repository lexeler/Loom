#if os(Linux) || os(Windows)
import CLoomHost
import Foundation

public enum HostAddress {
    public static func current() -> Data? {
        let bytes = loom_local_address().bytes
        let address = Data([bytes.0, bytes.1, bytes.2, bytes.3, bytes.4, bytes.5, bytes.6, bytes.7,
                            bytes.8, bytes.9, bytes.10, bytes.11, bytes.12, bytes.13, bytes.14, bytes.15])
        return address.contains { $0 != 0 } ? address : nil
    }
}
#endif

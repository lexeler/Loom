#if os(Windows) && LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices

/// The secrets of a program under its own id that still find what the program kept under an earlier id. A secret found there is copied to the
/// own folder, and the earlier folder is never changed, so the program can go back.
final class InheritedSecrets: PlatformSecrets {
    private let own: PlatformSecrets, earlier: PlatformSecrets

    init(own: PlatformSecrets, earlier: PlatformSecrets) { (self.own, self.earlier) = (own, earlier) }

    func accounts(service: String) throws -> [String] {
        Array(Set(try own.accounts(service: service)).union((try? earlier.accounts(service: service)) ?? [])).sorted()
    }

    func read(service: String, account: String) throws -> Data? {
        if let secret = try own.read(service: service, account: account) { return secret }
        guard let secret = try? earlier.read(service: service, account: account) else { return nil }
        try? own.add(secret, service: service, account: account)
        return secret
    }

    func add(_ secret: Data, service: String, account: String) throws { try own.add(secret, service: service, account: account) }
    func replace(_ secret: Data, service: String, account: String) throws -> Bool { try own.replace(secret, service: service, account: account) }
    func remove(service: String, account: String) throws { try own.remove(service: service, account: account) }
}
#endif

#if LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices

final class InheritedSecrets: PlatformSecrets {
    private let own: PlatformSecrets, earlier: PlatformSecrets, done: URL

    init(own: PlatformSecrets, earlier: PlatformSecrets, done: URL) { (self.own, self.earlier, self.done) = (own, earlier, done) }

    private var isDone: Bool { FileManager.default.fileExists(atPath: done.path) }

    func accounts(service: String) throws -> [String] {
        let accounts = try own.accounts(service: service)
        guard !isDone else { return accounts }
        return Array(Set(accounts).union((try? earlier.accounts(service: service)) ?? [])).sorted()
    }

    func read(service: String, account: String) throws -> Data? {
        if let secret = try own.read(service: service, account: account) { return secret }
        guard !isDone, let secret = try? earlier.read(service: service, account: account) else { return nil }
        if (try? own.add(secret, service: service, account: account)) != nil {
            try? FileManager.default.createDirectory(at: done.deletingLastPathComponent(), withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: done.path, contents: Data())
        }
        return secret
    }

    func add(_ secret: Data, service: String, account: String) throws { try own.add(secret, service: service, account: account) }
    func replace(_ secret: Data, service: String, account: String) throws -> Bool { try own.replace(secret, service: service, account: account) }
    func remove(service: String, account: String) throws { try own.remove(service: service, account: account) }
}
#endif

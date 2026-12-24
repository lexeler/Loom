import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Android)
import Android
#elseif canImport(Darwin)
import Darwin
#endif

final class LoomLockingDirectoryHost: LoomWritingDirectoryHost {
    var patience: TimeInterval = 10

    override func exclusively(_ change: () throws -> [String: Any]) throws -> [String: Any] {
        #if os(Windows)
        return try change()
        #else
        guard let directory = resolver.directory else { return try change() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = open(directory.appendingPathComponent(".lock").path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard file >= 0 else { throw LoomToolError("can't lock \(directory.path)") }
        defer { close(file) }
        let end = ProcessInfo.processInfo.systemUptime + patience
        while flock(file, LOCK_EX | LOCK_NB) != 0 {
            guard ProcessInfo.processInfo.systemUptime < end else { throw LoomToolError("another change is being written to \(directory.path); try again") }
            usleep(20_000)
        }
        return try change()
        #endif
    }
}

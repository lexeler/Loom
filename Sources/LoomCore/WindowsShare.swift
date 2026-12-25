import Foundation

package enum WindowsShare {
    package static func standardize(_ path: String) -> String? {
        guard path.hasPrefix("//") else { return nil }
        var parts: [Substring] = []
        for part in path.split(separator: "/") where part != "." {
            if part != ".." {
                parts.append(part)
            } else if parts.count > 2 {
                parts.removeLast()
            }
        }
        return "//" + parts.joined(separator: "/")
    }

    package static func resolve(_ path: String, to target: String, network: String) -> String {
        if target.hasPrefix(network + "/"), !path.hasPrefix(network + "/") { return "/" + target.dropFirst(network.count) }
        return target.hasPrefix("/") ? path : target
    }
}

package extension URL {
    var standardizedFile: URL {
        #if os(Windows)
        if let share = WindowsShare.standardize(path) { return URL(fileURLWithPath: share, isDirectory: hasDirectoryPath) }
        #endif
        return standardizedFileURL
    }

    var resolvedFile: URL { standardizedFile.linkedFile }

    var linkedFile: URL {
        let target = resolvingSymlinksInPath()
        #if os(Windows)
        let network = URL(fileURLWithPath: "UNC", isDirectory: true).path
        return URL(fileURLWithPath: WindowsShare.resolve(path, to: target.path, network: network), isDirectory: hasDirectoryPath)
        #else
        return target
        #endif
    }

    var allowsAtomicWrites: Bool {
        #if os(Windows)
        !resolvedFile.path.hasPrefix("//")
        #else
        true
        #endif
    }
}

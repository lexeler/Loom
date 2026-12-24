import Foundation
import LoomCore

public struct LoomServedSource: Equatable {
    public let id: String
    public let text: String
    public let url: URL

    public init(id: String, text: String, url: URL) {
        self.id = id
        self.text = text
        self.url = url
    }
}

public final class LoomSourceCatalog {
    public typealias Validate = (URL, Data) throws -> Void

    public static let maxImporters = 64
    static let maxDepth = 32

    private let lock = NSLock()
    private var screens: [String: URL] = [:]
    private var modules: [String: URL] = [:]
    private var imports: [String: [String]] = [:]
    private var reverse: [String: [String]]?
    private var lockReasons: [String: String]?
    private var unread: Set<String> = []
    private var check: Validate?
    private var version = 0
    private static let lockedScreenLock = NSLock()
    private static var lockedScreenStorage: ((String) -> Bool)?

    public static var lockedScreen: ((String) -> Bool)? {
        get {
            lockedScreenLock.lock()
            defer { lockedScreenLock.unlock() }
            return lockedScreenStorage
        }
        set {
            lockedScreenLock.lock()
            lockedScreenStorage = newValue
            lockedScreenLock.unlock()
        }
    }

    public init() {}

    public var generation: Int {
        lock.lock()
        defer { lock.unlock() }
        return version
    }

    public func update(screens next: [String: URL], validate: Validate? = nil) {
        var found: [String: URL] = [:]
        var ambiguous: Set<String> = []
        let folders = Set(next.values.map { $0.deletingLastPathComponent().standardizedFileURL })
        for folder in folders {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            for name in names where name.hasSuffix(".loom") && !name.hasPrefix(".") && !name.hasSuffix(".default.loom") && !name.hasSuffix(".test.loom") && !name.hasSuffix(".mock.loom") {
                let id = String(name.dropLast(".loom".count))
                guard next[id] == nil, LoomScreenID.isValid(id) else { continue }
                if found[id] != nil {
                    ambiguous.insert(id)
                }
                found[id] = folder.appendingPathComponent(name)
            }
        }
        for id in ambiguous {
            found[id] = nil
        }
        lock.lock()
        if screens != next || modules != found {
            screens = next
            modules = found
            imports = [:]
            reverse = nil
            lockReasons = nil
            unread = []
            version += 1
        }
        check = validate
        lock.unlock()
    }

    public var screenIDs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return screens.keys.sorted()
    }

    public var moduleIDs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return modules.keys.sorted()
    }

    public var hasModules: Bool {
        lock.lock()
        defer { lock.unlock() }
        return !modules.isEmpty
    }

    public func isModule(_ id: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return modules[id] != nil
    }

    public func url(of id: String) -> URL? {
        lock.lock()
        defer { lock.unlock() }
        return screens[id] ?? modules[id]
    }

    public var validate: Validate? {
        lock.lock()
        defer { lock.unlock() }
        return check
    }

    public func source(of id: String) -> LoomServedSource? {
        guard let url = url(of: id) else { return nil }
        let file = url.standardizedFileURL.resolvingSymlinksInPath()
        guard let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), info.isRegularFile == true,
              let size = info.fileSize, size <= LoomRuntimeLimits.sourceBytes, let data = try? Data(contentsOf: file) else { return nil }
        if let validate {
            guard (try? validate(file, data)) != nil else { return nil }
        }
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        return LoomServedSource(id: id, text: text, url: file)
    }

    private static func lines(of source: String, startingWith first: UInt8) -> [Substring] {
        source.utf8.split(whereSeparator: (10...13).contains).flatMap { line -> [Substring] in
            guard line.first(where: { $0 != 32 && $0 != 9 }) == first || line.contains(where: { $0 >= 128 }) else { return [] }
            return Substring(line).split(whereSeparator: \.isNewline)
        }
    }

    public static func localImports(in source: String) -> [String] {
        var found: [String] = []
        for line in lines(of: source, startingWith: UInt8(ascii: "i")) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("import "), let open = trimmed.range(of: "\"./") else { continue }
            let rest = trimmed[open.upperBound...]
            guard let close = rest.firstIndex(of: "\"") else { continue }
            let path = rest[..<close]
            guard path.hasSuffix(".loom"), !path.contains("/") else { continue }
            let id = String(path.dropLast(".loom".count))
            if !found.contains(id) {
                found.append(id)
            }
        }
        return found
    }

    public func directImports(of id: String) -> [String] {
        lock.lock()
        let started = version
        if let cached = imports[id] {
            lock.unlock()
            return cached
        }
        lock.unlock()
        guard let served = source(of: id) else {
            lock.lock()
            if version == started, screens[id] != nil || modules[id] != nil { unread.insert(id) }
            lock.unlock()
            return []
        }
        let found = LoomSourceCatalog.localImports(in: served.text)
        let known = found.filter { isModule($0) }
        lock.lock()
        if version == started { imports[id] = known }
        lock.unlock()
        return known
    }

    public func closure(of id: String) -> Set<String> {
        var seen: Set<String> = []
        var queue = directImports(of: id)
        var steps = 0
        while !queue.isEmpty, steps < LoomSourceCatalog.maxDepth * 8 {
            steps += 1
            let next = queue.removeFirst()
            guard seen.insert(next).inserted else { continue }
            queue.append(contentsOf: directImports(of: next))
        }
        return seen
    }

    public func importers() -> [String: [String]] {
        lock.lock()
        let missing = unread
        lock.unlock()
        let arrived = missing.contains { source(of: $0) != nil }
        lock.lock()
        if arrived {
            reverse = nil
            lockReasons = nil
            unread = []
            version += 1
        }
        if let reverse {
            lock.unlock()
            return reverse
        }
        let ids = screens.keys.sorted()
        let started = version
        lock.unlock()
        var built: [String: [String]] = [:]
        for screen in ids {
            for module in closure(of: screen) {
                built[module, default: []].append(screen)
            }
        }
        lock.lock()
        if version == started { reverse = built }
        lock.unlock()
        return built
    }

    public func importers(of module: String) -> [String] {
        importers()[module] ?? []
    }

    public func lockReason(of module: String) -> String? {
        let table = importers()
        lock.lock()
        let started = version
        if let cached = lockReasons {
            lock.unlock()
            return cached[module]
        }
        lock.unlock()
        let lockedScreen = LoomSourceCatalog.lockedScreen
        var reasons: [String: String] = [:]
        var sensitive: [String: Bool] = [:]
        var missing: Set<String> = []
        for (id, screens) in table {
            for screen in screens {
                if lockedScreen?(screen) == true {
                    reasons[id] = "\(id) is part of \(screen), a locked screen, and can't be changed"
                    break
                }
                if sensitive[screen] == nil {
                    let served = source(of: screen)
                    if served == nil { missing.insert(screen) }
                    sensitive[screen] = served.map { LoomSourceCatalog.isSensitive($0.text) } ?? false
                }
                if sensitive[screen] == true {
                    reasons[id] = "\(id) is part of \(screen), a sensitive screen, and can't be changed"
                    break
                }
            }
        }
        lock.lock()
        if reverse == table, version == started {
            lockReasons = reasons
            unread.formUnion(missing)
        }
        lock.unlock()
        return reasons[module]
    }

    public static func isSensitive(_ source: String) -> Bool {
        lines(of: source, startingWith: UInt8(ascii: "m")).contains { line in
            let compact = line.replacingOccurrences(of: " ", with: "")
            return compact.hasPrefix("metasensitive=") && !compact.hasPrefix("metasensitive=false")
        }
    }
}


extension LoomSourceCatalog {
    public static func moduleDependents(_ ids: Set<String>, among screens: Set<String>, catalog: LoomSourceCatalog?) -> Set<String> {
        guard let catalog else { return [] }
        let modules = ids.filter { catalog.isModule($0) }
        guard !modules.isEmpty else { return [] }
        return Set(screens.filter { !catalog.closure(of: $0).isDisjoint(with: modules) })
    }
}

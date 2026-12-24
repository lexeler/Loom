import Foundation
import LoomCore

extension LoomUserPrelude {
    public struct Screen {
        public let id: String
        public let servedKey: String
        public let sourceID: String?
        public let modules: LoomModuleResolver?
        public let source: () -> Data?

        public init(id: String, servedKey: String = "", sourceID: String? = nil, modules: LoomModuleResolver? = nil, source: @escaping () -> Data?) {
            self.id = id
            self.servedKey = servedKey
            self.sourceID = sourceID
            self.modules = modules
            self.source = source
        }
    }

    public enum Status: Equatable {
        case inactive
        case waiting(String)
        case applied
        case fallback(String)
    }

    public struct Summary: Equatable {
        public let screens: Int
        public let compiled: Int
        public let cached: Int
        public let failed: Int
        public let skipped: Int
        public let unaffected: Int
        public let seconds: Double
    }

    public struct Counters: Equatable {
        public var lookups: Int
        public var reads: Int
        public var verifications: Int
        public var decodes: Int
        public var contractChecks: Int
        public var prewarms: Int

        public init(lookups: Int = 0, reads: Int = 0, verifications: Int = 0, decodes: Int = 0, contractChecks: Int = 0, prewarms: Int = 0) {
            self.lookups = lookups
            self.reads = reads
            self.verifications = verifications
            self.decodes = decodes
            self.contractChecks = contractChecks
            self.prewarms = prewarms
        }
    }

    public static let waitingReason = "the user prelude hasn't compiled this screen yet"
    public static let changedReason = "the screen changed, so it is compiling again with the user prelude"
    public static let sourcesUnavailableReason = "the screen sources aren't available yet"
    public static let noSourceReason = "this screen has no source to compile"
    public static let missingReason = "the compiled copy is missing or was changed, so it is compiling again"
    public static let cacheExtension = "loomc"
    static let cacheVersion = 3
    static let maxCacheBytes = 16 << 20
    static let maxHeaderBytes = 256 << 10

    enum Compiled: Equatable {
        case memory(Data)
        case file
        case failure(String)
        case served

        var isMemory: Bool {
            if case .memory = self { return true }
            return false
        }
    }

    struct Entry: Equatable {
        let servedKey: String
        let key: String
        let compiled: Compiled
    }

    struct Table {
        let key: String
        let url: URL
        var entries: [String: Entry]
        var ineligible: Set<String>

        func missing(_ open: Set<String>, servedKey: (String) -> String?) -> Set<String> {
            return open.filter { id in
                guard let entry = entries[id] else { return !ineligible.contains(id) }
                return entry.servedKey != servedKey(id)
            }
        }
    }

    enum Outcome {
        case compiled
        case cached
        case failed
        case skipped
        case unaffected
        case transient(String)
        case stale
    }

    final class Tally {
        private let lock = NSLock()
        private(set) var compiled = 0
        private(set) var cached = 0
        private(set) var failed = 0
        private(set) var skipped = 0
        private(set) var unaffected = 0
        private(set) var transient: Set<String> = []

        func add(_ outcome: Outcome) {
            lock.lock()
            defer { lock.unlock() }
            switch outcome {
            case .compiled: compiled += 1
            case .cached: cached += 1
            case .failed: failed += 1
            case .skipped: skipped += 1
            case .unaffected: unaffected += 1
            case let .transient(id): transient.insert(id)
            case .stale: break
            }
        }
    }

    enum Use {
        case open
        case prewarm(evicting: Bool)

        var isPrewarm: Bool {
            if case .prewarm = self { return true }
            return false
        }
    }

    static func screenLiterals(in document: Document, valid: (String) -> Bool) -> [String] {
        document.memoized("userPreludeScreenLiterals") {
            var seen: Set<String> = []
            var found: [String] = []
            func note(_ text: String) {
                guard found.count < 64, text.utf8.count <= 96, text.utf8.contains(UInt8(ascii: ".")),
                      valid(text), seen.insert(text).inserted else { return }
                found.append(text)
            }
            func note(_ value: Value, depth: Int = 0) {
                switch value {
                case let .string(text):
                    note(text)
                case let .list(items) where depth < 4:
                    for item in items { note(item, depth: depth + 1) }
                case let .record(record) where depth < 4:
                    for key in record.keys { note(key) }
                    for item in record.values { note(item, depth: depth + 1) }
                default:
                    break
                }
            }
            for expr in document.exprs {
                for instr in expr.code {
                    switch instr {
                    case let .push(value): note(value)
                    case let .makeRecord(literal): for key in literal.keys { note(key) }
                    default: break
                    }
                }
            }
            for slot in document.state { note(slot.initial) }
            for node in document.nodes {
                for prop in node.props {
                    if case let .constant(value) = prop.value { note(value) }
                }
            }
            return found
        }
    }

    static func status(_ entry: Entry?, unavailable: Bool, servedKey: @autoclosure () -> String) -> Status {
        guard let entry else { return .waiting(unavailable ? Self.sourcesUnavailableReason : Self.waitingReason) }
        guard entry.servedKey == servedKey() else { return .waiting(Self.changedReason) }
        if case let .failure(reason) = entry.compiled { return .fallback(reason) }
        return .applied
    }

    static func describes(_ header: [String: Any], id: String, key: String) -> Bool {
        header["v"] as? Int == cacheVersion && header["id"] as? String == id && header["key"] as? String == key
    }

    static func lengthPrefix(_ length: Int) -> Data {
        Data([UInt8((length >> 24) & 0xff), UInt8((length >> 16) & 0xff), UInt8((length >> 8) & 0xff), UInt8(length & 0xff)])
    }

    static func hasBody(_ header: [String: Any]) -> Bool {
        header["failure"] == nil && header["unchanged"] == nil
    }

    static func headerLength(_ prefix: Data, fileSize: Int) -> Int? {
        let bytes = Array(prefix)
        guard bytes.count == 4 else { return nil }
        let length = Int(bytes[0]) << 24 | Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
        guard length > 0, length <= maxHeaderBytes, length <= fileSize - 4 else { return nil }
        return length
    }

    struct Analyses {
        private var recent: [(key: String, changes: LoomPreludeChanges)] = []

        func cached(_ key: String) -> LoomPreludeChanges? {
            recent.first { $0.key == key }?.changes
        }

        mutating func record(_ changes: LoomPreludeChanges, key: String) {
            recent.removeAll { $0.key == key }
            recent.insert((key, changes), at: 0)
            if recent.count > 2 { recent.removeLast() }
        }
    }

    static func unaffected(_ source: String, changes: @autoclosure () -> LoomPreludeChanges) -> Bool {
        !LoomCompilation.mayImportModules(source) && !changes().affects(source)
    }
}

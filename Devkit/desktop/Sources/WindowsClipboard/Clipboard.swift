import Foundation

enum Format: UInt32 {
    case text, url, files, png, telegramText, concealed, bitmap

    var limit: Int {
        switch self {
        case .text, .files, .telegramText: return 4 << 20
        case .url: return 128 << 10
        case .png: return 16 << 20
        case .concealed: return 16
        case .bitmap: return 64 << 20
        }
    }
}

protocol ClipboardOwner: AnyObject {
    var sequence: UInt32 { get }
    func open(writing: Bool) -> Bool
    func close() -> UInt32?
    func empty() -> Bool
    func size(_ format: Format) -> Int
    func read(_ format: Format, count: Int) -> [UInt8]?
    func publish(_ format: Format, bytes: [UInt8]) -> Bool
}

final class Clipboard {
    private static let patience = 0.1
    private let lock = NSLock()
    private let owner: ClipboardOwner
    private var published = Set<Format>()
    private let cancelled: () -> Bool

    init(_ owner: ClipboardOwner, cancelled: @escaping () -> Bool = { Task.isCancelled }) {
        self.owner = owner
        self.cancelled = cancelled
    }

    var changeCount: Int { Int(owner.sequence) }

    private func access<T>(writing: Bool = false, _ body: () -> T?) -> (value: T, revision: Int)? {
        lock.lock()
        defer { lock.unlock() }
        let deadline = ProcessInfo.processInfo.systemUptime + Self.patience
        while !cancelled() {
            if owner.open(writing: writing) {
                let value = cancelled() ? nil : body()
                guard let revision = owner.close(), let value else { return nil }
                return (value, Int(revision))
            }
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            Thread.sleep(forTimeInterval: 0.005)
        }
        return nil
    }

    private func load(_ format: Format) -> [UInt8]? {
        let count = owner.size(format)
        guard count > 0, count <= format.limit, !cancelled(),
              let bytes = owner.read(format, count: count), bytes.count == count else { return nil }
        return bytes
    }

    func holds(_ format: Format) -> Bool { (1...format.limit).contains(owner.size(format)) }

    func snapshot<T>(_ body: ((Format) -> [UInt8]?) -> T?) -> T? {
        access {
            let sequence = owner.sequence
            let result = body(load)
            return sequence == owner.sequence && !cancelled() ? result : nil
        }?.value
    }

    func read(_ format: Format) -> [UInt8]? { snapshot { $0(format) } }

    func replace(_ offers: [Format: [UInt8]]) -> Bool { publish(offers) != nil }

    func publish(_ offers: [Format: [UInt8]]) -> Int? {
        access(writing: true) { commit(offers) }?.revision
    }

    func update(_ format: Format, bytes: [UInt8]?, revision: Int?) -> Int? {
        access(writing: true) { () -> Void? in
            var offers: [Format: [UInt8]] = [:]
            if let revision {
                guard revision == changeCount else { return nil }
                for existing in published where existing != format {
                    guard let value = load(existing) else { return nil }
                    offers[existing] = value
                }
                guard revision == changeCount else { return nil }
            }
            offers[format] = bytes
            return commit(offers)
        }?.revision
    }

    private func commit(_ offers: [Format: [UInt8]]) -> Void? {
        guard offers.allSatisfy({ !$1.isEmpty && $1.count <= $0.limit }),
              !cancelled(), owner.empty() else { return nil }
        published.removeAll()
        var payloads = offers
        if payloads[.text] == nil { payloads[.text] = offers[.url] }
        for kind: Format in [.concealed, .files, .png, .telegramText, .url, .text] {
            guard let bytes = payloads[kind] else { continue }
            guard !cancelled(), owner.publish(kind, bytes: bytes) else {
                _ = owner.empty()
                return nil
            }
        }
        published = Set(offers.keys)
        return ()
    }
}

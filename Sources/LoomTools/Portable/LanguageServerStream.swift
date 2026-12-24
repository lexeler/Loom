import Foundation
import LoomCore

struct LoomServerFrames {
    enum Item: Equatable {
        case message(Data)
        case tooLarge(Int)
        case broken

        var count: Int {
            if case let .message(data) = self { return data.count }
            return 0
        }
    }

    static let maxHeaderBytes = 4096
    static let maxMessageBytes = 8 << 20
    private var buffer = Data()
    private var skipped = 0
    private(set) var isBroken = false

    mutating func append(_ data: Data) -> [Item] {
        guard !isBroken else { return [] }
        var items: [Item] = [], data = data
        if skipped > 0 {
            let count = min(skipped, data.count)
            data = Data(data.dropFirst(count))
            skipped -= count
        }
        buffer.append(data)
        while !buffer.isEmpty {
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if buffer.count > Self.maxHeaderBytes { items.append(fail()) }
                break
            }
            guard end.lowerBound - buffer.startIndex <= Self.maxHeaderBytes, let length = Self.length(buffer[buffer.startIndex..<end.lowerBound]) else {
                items.append(fail())
                break
            }
            let available = buffer.endIndex - end.upperBound
            if length > Self.maxMessageBytes {
                items.append(.tooLarge(length))
                skipped = max(0, length - available)
                buffer = Data(buffer.dropFirst(end.upperBound - buffer.startIndex + min(available, length)))
                continue
            }
            guard available >= length else { break }
            items.append(.message(Data(buffer[end.upperBound..<end.upperBound + length])))
            buffer = Data(buffer[(end.upperBound + length)...])
        }
        return items
    }

    private mutating func fail() -> Item {
        isBroken = true
        buffer = Data()
        return .broken
    }

    private static func length(_ header: Data) -> Int? {
        for line in String(decoding: header, as: UTF8.self).components(separatedBy: "\r\n") {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].lowercased() == "content-length" else { continue }
            guard let value = Int(parts[1].trimmingCharacters(in: .whitespaces)), value >= 0 else { return nil }
            return value
        }
        return nil
    }

    static func frame(_ message: [String: Any]) -> Data {
        let body = (try? JSONSerialization.data(withJSONObject: message)) ?? Data()
        return Data("Content-Length: \(body.count)\r\n\r\n".utf8) + body
    }
}

final class LoomServerQueue {
    private let condition = NSCondition()
    private var messages: [[String: Any]] = []
    private var sizes: [Int] = []
    private var waitingBytes = 0
    private static let maxWaiting = 1024
    static let maxWaitingBytes = 32 << 20
    private var isClosed = false

    func push(_ message: [String: Any], bytes: Int = 0) {
        condition.lock()
        defer { condition.unlock() }
        if message["method"] as? String == "$/cancelRequest", let id = (message["params"] as? [String: Any])?["id"] {
            let key = LoomLanguageServer.key(id)
            for index in messages.indices where messages[index]["method"] != nil && messages[index]["id"].map(LoomLanguageServer.key) == key { messages[index]["cancelled"] = true }
            return
        }
        while messages.count >= Self.maxWaiting || !messages.isEmpty && waitingBytes + bytes > Self.maxWaitingBytes { condition.wait() }
        messages.append(message)
        sizes.append(bytes)
        waitingBytes += bytes
        condition.broadcast()
    }

    func close() {
        condition.lock()
        isClosed = true
        condition.broadcast()
        condition.unlock()
    }

    func next(wait: Bool) -> (message: [String: Any]?, isClosed: Bool) {
        condition.lock()
        defer { condition.unlock() }
        while wait, messages.isEmpty, !isClosed { condition.wait() }
        guard !messages.isEmpty else { return (nil, isClosed) }
        condition.broadcast()
        waitingBytes -= sizes.removeFirst()
        return (messages.removeFirst(), false)
    }
}

extension LoomLanguageServer {
    public func run(input: FileHandle, output: FileHandle) -> Int32 {
        #if !os(Windows)
        signal(SIGPIPE, SIG_IGN)
        #endif
        let queue = LoomServerQueue()
        let reader = Thread {
            var frames = LoomServerFrames()
            while !frames.isBroken {
                let isOpen = autoreleasepool {
                    let data = input.availableData
                    for item in frames.append(data) { queue.push(Self.message(item), bytes: item.count) }
                    return !data.isEmpty
                }
                if !isOpen { break }
            }
            queue.close()
        }
        reader.stackSize = 1 << 20
        reader.start()
        while true {
            let (message, isClosed) = queue.next(wait: !hasWork)
            if message == nil, isClosed { return exitCode ?? 1 }
            do {
                try autoreleasepool {
                    for answer in message.map(handle) ?? work() {
                        let frame = LoomServerFrames.frame(answer)
                        if #available(macOS 10.15.4, *) { try output.write(contentsOf: frame) } else { output.write(frame) }
                    }
                }
            } catch {
                return 1
            }
            if let exitCode, isFinished { return exitCode }
        }
    }

    static func message(_ item: LoomServerFrames.Item) -> [String: Any] {
        switch item {
        case let .message(data):
            guard let value = LoomJSON.decodeUTF8(data, maxBytes: LoomServerFrames.maxMessageBytes, maxNodes: 200_000, maxDepth: 48)?.json else { return ["failure": -32700, "text": "The message is not valid JSON in UTF-8"] }
            return value as? [String: Any] ?? ["failure": -32600, "text": "A message is one JSON object"]
        case let .tooLarge(count): return ["failure": -32600, "text": "The message has \(count) bytes, the limit is \(LoomServerFrames.maxMessageBytes)"]
        case .broken: return ["failure": -32700, "text": "Expected a Content-Length header"]
        }
    }
}

#if !canImport(ObjectiveC)
private func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result {
    try body()
}
#endif

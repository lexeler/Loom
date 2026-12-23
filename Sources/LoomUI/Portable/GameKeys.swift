import LoomCore

public final class LoomGameKeys {
    public typealias Release = (name: String, events: [(name: String, arguments: [Value])])

    private let hearsPress: Bool
    private let hearsRelease: Bool
    private let hearsKeyUp: Bool
    private var names: [String: String] = [:]
    private var taken: Set<String> = []

    public init(_ document: Document, hearsKeyUp: Bool) {
        let key = document.handlers.first { $0.name == "key" }
        hearsPress = key != nil
        hearsRelease = (key?.parameters ?? 0) >= 2
        self.hearsKeyUp = hearsKeyUp && document.handlers.contains { $0.name == "keyUp" }
    }

    public var hasTaken: Bool { !taken.isEmpty }
    public var pressed: [String] { names.keys.sorted() }
    public var list: Value { .list(Set(names.values).sorted().map(Value.string)) }

    public func press(_ key: String, name: String, isRepeat: Bool, drives: Bool = false, offer: ([Value]) -> Bool) -> Bool {
        if !isRepeat {
            names[key] = name
            taken.remove(key)
        }
        guard hearsPress || hearsKeyUp || drives else { return false }
        guard !isRepeat else { return taken.contains(key) }
        taken.insert(key)
        guard hearsPress else { return drives }
        if offer([.string(name), .bool(true)]) || drives { return true }
        taken.remove(key)
        return false
    }

    public func release(_ key: String) -> Release? {
        guard let name = names.removeValue(forKey: key), taken.remove(key) != nil else { return nil }
        var events: [(name: String, arguments: [Value])] = []
        if hearsKeyUp { events.append(("keyUp", [.string(name)])) }
        if hearsRelease { events.append(("key", [.string(name), .bool(false)])) }
        return (name, events)
    }
}

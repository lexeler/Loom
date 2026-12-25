struct ScopeName {
    let text: String
    let mark: UInt64

    init(_ text: String) {
        self.text = text
        let bytes = text.utf8
        let isASCII = bytes.count == text.utf16.count
        let ends = UInt64(bytes.first ?? 0) &* 31 &+ UInt64(bytes.last ?? 0)
        mark = isASCII ? 1 << ((ends &+ UInt64(truncatingIfNeeded: bytes.count) &* 11) & 63) : .max
    }
}

struct ScopeTable<Value> {
    static var listedNames: Int { 8 }

    private(set) var entries: [(name: ScopeName, value: Value)] = []
    private var marks: UInt64 = 0
    private var indices: [String: Int] = [:]

    init() {}

    init(_ values: [String: Value]) {
        entries.reserveCapacity(values.count)
        for (name, value) in values { self[name] = value }
    }

    var isEmpty: Bool { entries.isEmpty }

    var names: [String] { entries.map(\.name.text) }

    private func index(of name: ScopeName) -> Int? {
        guard marks & name.mark != 0 else { return nil }
        if entries.count > Self.listedNames { return indices[name.text] }
        for index in entries.indices where entries[index].name.mark & name.mark != 0 && entries[index].name.text == name.text { return index }
        return nil
    }

    subscript(_ name: ScopeName) -> Value? {
        get { index(of: name).map { entries[$0].value } }
        set {
            switch (index(of: name), newValue) {
            case let (index?, value?): entries[index].value = value
            case let (index?, nil): remove(at: index)
            case let (nil, value?): append(name, value)
            case (nil, nil): break
            }
        }
    }

    subscript(_ name: String) -> Value? {
        get { entries.isEmpty ? nil : self[ScopeName(name)] }
        set { self[ScopeName(name)] = newValue }
    }

    mutating func reserveCapacity(_ count: Int) { entries.reserveCapacity(count) }

    private mutating func append(_ name: ScopeName, _ value: Value) {
        marks |= name.mark
        if entries.isEmpty { entries.reserveCapacity(4) }
        entries.append((name, value))
        if entries.count > Self.listedNames + 1 {
            indices[name.text] = entries.count - 1
        } else if entries.count > Self.listedNames {
            indexNames()
        }
    }

    private mutating func remove(at index: Int) {
        entries.remove(at: index)
        if entries.count > Self.listedNames { indexNames() }
    }

    private mutating func indexNames() {
        indices.removeAll(keepingCapacity: true)
        for (index, entry) in entries.enumerated() { indices[entry.name.text] = index }
    }
}

import Foundation

public enum LoomImageNames {
    public static var named: (String) -> LoomImage? = { LoomImage(named: $0) }

    static var watched: [String: Int] = [:]

    public static func watch(_ name: String) {
        watched[name, default: 0] += 1
    }

    public static func isWatched(_ name: String) -> Bool {
        !watched.isEmpty && watched[name] != nil
    }

    public static func unwatch(_ name: String) {
        guard let count = watched[name] else { return }
        watched[name] = count > 1 ? count - 1 : nil
        if count <= 1 { drop(name) }
    }

    public static func invalidate(_ names: Set<String>) {
        guard !names.isEmpty else { return }
        guard Thread.isMainThread else {
            DispatchQueue.main.async { invalidate(names) }
            return
        }
        refresh(names)
    }

    public static func forget(_ names: Set<String>) {
        guard !names.isEmpty else { return }
        letGo(names)
    }
}

#if LOOM_PORTABLE
extension LoomImageNames {
    public static var refresh: (Set<String>) -> Void = { _ in }
    public static var letGo: (Set<String>) -> Void = { _ in }

    static func drop(_ name: String) { letGo([name]) }
}
#endif

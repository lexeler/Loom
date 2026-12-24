import LoomCore

struct PageSearch {
    static let height = 50.0
    static let field = "navigation.search"
    static let band = "navigation.search.band"
    private static let duration = 0.2
    private static let curve = LoomTimingCurve(.named("easeOut"))
    private static let editingKeys: Set<String> = ["delete", "forwardDelete", "left", "right", "home", "end", "tab", "escape"]

    private(set) var isShown = false
    private(set) var query = ""
    private var slide: (from: Double, since: Double)?
    private var wasIdle = false

    static func slot(of content: Screen) -> String? { content.meta("search")?.asString }

    static func offers(_ key: String, to content: Screen) -> Bool { !editingKeys.contains(key) || content.document.functions.contains("ui.pass") }

    mutating func show(_ shown: Bool, slides: Bool, at time: Double) {
        slide = slides ? (hidden(at: time) ?? 1, time) : nil
        (isShown, wasIdle) = (shown, false)
    }

    mutating func finds(_ text: String) -> Bool {
        defer { query = text }
        return text != query
    }

    mutating func takesKeyboard(whenIdle isIdle: Bool) -> Bool {
        defer { wasIdle = isIdle }
        return isIdle && !wasIdle
    }

    func hidden(at time: Double) -> Double? {
        let target = isShown ? 0.0 : 1, progress = slide.map { (time - $0.since) / Self.duration } ?? 1
        guard let slide, progress < 1 else { return isShown ? 0 : nil }
        return slide.from + (target - slide.from) * Self.curve.value(at: max(0, progress))
    }
}

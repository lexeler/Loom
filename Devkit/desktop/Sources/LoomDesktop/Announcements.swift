import CLoomHost
import LoomCore

struct Announcements {
    private struct Line {
        let part: UInt32
        let text: String
        var ends: Double?
    }

    static let limit = 8

    private var lines: [Line] = []
    private var last: UInt32 = 0

    mutating func add(_ text: String) {
        guard !text.isEmpty else { return }
        last = last % 1_000 + 1
        lines = lines.suffix(Self.limit - 1) + [Line(part: .max - last, text: text)]
    }

    mutating func clear() { lines = [] }

    mutating func nodes(at time: Double, on screen: Screen) -> (nodes: [Access.Node], next: Double?) {
        lines.removeAll { $0.ends.map { time >= $0 } ?? false }
        for i in lines.indices { lines[i].ends = min(lines[i].ends ?? .infinity, time + BusySpeech.staysDone) }
        return (lines.map { Access.Node(element: screen.runtime.root, screen: screen, part: $0.part, role: .text, label: $0.text, speaks: true) },
                lines.compactMap(\.ends).min())
    }
}

#if !os(Android)
extension Desktop {
    static func announce(_ text: String) {
        let window = windows.values.first { $0.perform { Screen.isWindowActive() } } ?? main
        window.perform {
            window.announcements.add(text)
            loom_host_redraw()
        }
    }
}
#endif

#if LOOM_CAPTURE
import LoomCore
import LoomRenderer

final class NeedlessDrawing: CheckKind {
    static let name = "needless-drawing"
    static let limit = 15

    private let watch = DrawingWatch()
    private var stamps: [ObjectIdentifier: UInt32] = [:]
    private var runs: [ObjectIdentifier: Int] = [:]
    private var picture: [SIMD4<UInt8>] = []

    func start(_ screen: Screen) { screen.painter.watch = watch }

    func see(_ frame: CheckFrame) -> [CheckFinding] {
        let before = stamps, isStill = frame.changed.scrolled.isEmpty && !frame.changed.resized && !frame.changed.rows
        stamps = Dictionary(frame.items.map { (ObjectIdentifier($0.element), $0.element.styleStamp) }, uniquingKeysWith: { $1 })
        let causes = frame.items.filter { item in
            let id = ObjectIdentifier(item.element)
            return watch.due.contains(id) || before[id].map { $0 != stamps[id] } == true
        }
        let shown = isStill && !causes.isEmpty ? frame.picture()?.pixels ?? [] : [], isSame = !shown.isEmpty && shown == picture
        picture = shown
        let known = runs
        runs = isSame ? Dictionary(causes.map { (ObjectIdentifier($0.element), (known[ObjectIdentifier($0.element)] ?? 0) + 1) }, uniquingKeysWith: { first, _ in first }) : [:]
        return causes.filter { runs[ObjectIdentifier($0.element)] == Self.limit }.map { item in
            let asks = watch.due.contains(ObjectIdentifier(item.element))
            return CheckFinding(kind: Self.name, line: item.line, element: item.name, data: frame.data, step: frame.step, frame: frame.index,
                                message: "\(asks ? "asks for a new frame" : "changes") \(Self.limit) times in a row although the picture stays the same", values: ["frames": Double(Self.limit)])
        }
    }
}
#endif

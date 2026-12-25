#if LOOM_CAPTURE
import CLoomHost
import Foundation
import LoomCompiler
import LoomCore
#if os(Linux) || os(Windows)
@_spi(LoomDesktop) import LoomTools
#endif

struct CheckReport: Encodable {
    struct Run: Encodable {
        let data: String
        let rows: Int
        let size: [Int]
        let steps: [String]
        let frames: Int
        let seconds: Double
    }

    let document: String
    var runs: [Run] = []
    var findings: [CheckFinding] = []

    var text: String {
        let file = URL(fileURLWithPath: document).lastPathComponent
        return findings.map { "\(file):\($0.line): \($0.kind): \($0.message) (\($0.element), data \($0.data), step \($0.step), frame \($0.frame))" }.joined(separator: "\n")
    }
}

enum ScreenCheck {
    static let data = ["mock", "none", "one", "many"]
    static let steps = ["open", "scroll", "resize", "close"]
    private static var body: (() -> Bool)?

    static func run(_ file: URL, options: Options, kinds: [any CheckKind.Type] = CheckKinds.all) throws -> CheckReport {
        let wanted = options.checkSteps ?? steps, cases = options.checkData ?? data
        let chosen = kinds.filter { options.checkKinds?.contains($0.name) != false }
        if let unknown = wanted.first(where: { !steps.contains($0) }) { throw Failure("unknown step \(unknown); steps: \(steps.joined(separator: ", "))") }
        if let unknown = cases.first(where: { !data.contains($0) }) { throw Failure("unknown data \(unknown); data: \(data.joined(separator: ", "))") }
        if let unknown = options.checkKinds?.first(where: { name in !kinds.contains { $0.name == name } }) { throw Failure("unknown finding \(unknown); findings: \(kinds.map { $0.name }.joined(separator: ", "))") }
        var report = CheckReport(document: file.path), seen: Set<String> = []
        var waiting = cases[...]
        var running: (runner: Runner, rows: Int, started: ContinuousClock.Instant)?
        var opened: ((String, Int) throws -> (Runner, Int))?
        try host(scale: options.scale) {
            if opened == nil {
                let prelude = try Prelude.cached(options.prelude)
                var registry = prelude.libraries
                #if os(Linux) || os(Windows)
                registry = try LoomPortableCheck.fixtureRegistry(for: file, base: registry)
                #endif
                let document = try Screen.compile(file, prelude: prelude, registry: registry)
                let base = try Scenario(options.mock, name: options.scenario)
                let size = options.size ?? CGSize(width: base.width ?? 380, height: base.height ?? 720)
                opened = { name, many in
                    func screen(_ many: Int) throws -> (screen: Screen, rows: Int) {
                        var values = base, settings = options
                        let (state, rows) = CheckData.state(name, document: document, mock: base.state, many: many)
                        values.state = state
                        settings.size = size
                        let fixture = Screen.Fixture(document: document, scenario: values, registry: registry, libraries: { $0 }, prepare: { _ in })
                        return (try Screen(settings, fixture: fixture), rows)
                    }
                    var many = many
                    if name == "many", many > CheckData.manyBuilt {
                        let small = try screen(CheckData.manyBuilt / 2)
                        if small.rows > 0 {
                            let before = eagerRows(small.screen, size: size, scale: options.scale)
                            let after = eagerRows(try screen(CheckData.manyBuilt).screen, size: size, scale: options.scale)
                            if after >= before + max(4, before / 4) { many = CheckData.manyBuilt }
                        }
                    }
                    let made = try screen(many)
                    return (Runner(made.screen, size: size, scale: options.scale, data: name, steps: wanted, kinds: chosen.map { $0.init() }), made.rows)
                }
            }
            if let (runner, rows, started) = running, let open = opened {
                if rows > CheckData.manyBuilt, runner.buildsEveryRow {
                    let (smaller, count) = try open(runner.data, CheckData.manyBuilt)
                    running = (smaller, count, started)
                    return true
                }
                if runner.advance() { return true }
                runner.finish()
                for finding in runner.findings where seen.insert("\(finding.kind) \(finding.line)").inserted { report.findings.append(finding) }
                report.runs.append(.init(data: runner.data, rows: rows, size: [Int(runner.size.width), Int(runner.size.height)], steps: wanted,
                                         frames: runner.index, seconds: (.now - started) / .seconds(1)))
                running = nil
            }
            guard !waiting.isEmpty, let open = opened else { return false }
            let started = ContinuousClock.now
            let (runner, rows) = try open(waiting.removeFirst(), CheckData.many)
            running = (runner, rows, started)
            return true
        }
        return report
    }

    private static func eagerRows(_ screen: Screen, size: CGSize, scale: Double) -> Int {
        screen.frame(size, scale: scale, time: 1)
        var count = 0
        func visit(_ e: Element) {
            if e.kind == .forEach, !e.isLazy { count += e.children.count }
            e.children.forEach(visit)
        }
        if let root = screen.runtime.root { visit(root) }
        return count
    }

    private static func host(scale: Double, _ turn: () throws -> Bool) throws {
        let image = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: image) }
        var failure: Error?
        var captured = false
        withoutActuallyEscaping(turn) { turn in
            body = {
                do { return try turn() } catch {
                    failure = error
                    return false
                }
            }
            defer { body = nil }
            captured = loom_host_capture(image.path, 16, 16, Float(scale), { _, _, _, _ in }, { _, _, _, _, _, _ in },
                                         { _, _, _, _, _ in }, { _, _, _ in }, { _ in ScreenCheck.body?() ?? false })
        }
        if let failure { throw failure }
        guard captured else { throw Failure("could not start the headless host") }
    }

    private final class Runner {
        private enum Turn {
            case rest
            case scroll(CGFloat)
            case resize(CGFloat)
        }

        private static let frameTime = 1.0 / 60
        private let screen: Screen
        private let scale: Double
        private let kinds: [any CheckKind]
        private var turns: [(step: String, turn: Turn)] = []
        private(set) var findings: [CheckFinding] = []
        private(set) var index = 0
        private var views = 0
        var buildsEveryRow: Bool { index == 1 && views > 4_000 }
        private(set) var size: CGSize
        let data: String
        private var time = 1.0
        private var changes = -1
        private var animated = 0.0
        private var rows: [ObjectIdentifier: [Value]] = [:]
        private var list: Element?
        private let pictures = CheckPictures()

        init(_ screen: Screen, size: CGSize, scale: Double, data: String, steps: [String], kinds: [any CheckKind]) {
            self.screen = screen
            self.size = size
            self.scale = scale
            self.data = data
            self.kinds = kinds
            turns = steps.flatMap { step in Self.turns(step, width: size.width).map { (step, $0) } }
            screen.clock.uptime = { [unowned self] in time }
            pictures.hold(screen.images)
            for kind in kinds { kind.start(screen) }
            let announce = screen.session.flushed
            screen.session.flushed = { [unowned self] result, animation in
                announce?(result, animation)
                let duration = max(result.animation, animation)
                if duration > 0 { animated = max(animated, time + duration) }
            }
        }

        private static func turns(_ step: String, width: CGFloat) -> [Turn] {
            func rest(_ count: Int) -> [Turn] { Array(repeating: .rest, count: count) }
            func scroll(_ count: Int, by distance: CGFloat) -> [Turn] { Array(repeating: .scroll(distance), count: count) }
            switch step {
            case "open":
                return rest(45)
            case "scroll":
                return scroll(60, by: -40) + scroll(30, by: 40) + rest(20) + scroll(30, by: 40) + rest(20)
            case "resize":
                return [width - 60, width + 120, width].flatMap { [.resize(max(200, $0))] + rest(10) }
            default:
                return []
            }
        }

        func advance() -> Bool {
            guard index < turns.count else { return false }
            let (step, turn) = turns[index]
            var changed = CheckFrame.Changes()
            switch turn {
            case .rest:
                break
            case .scroll(let distance):
                if index == 0 || list?.parent == nil { list = scroller() }
                if let list { scroll(list, by: distance, into: &changed) }
            case .resize(let width):
                size.width = width
                changed.resized = true
            }
            time += Self.frameTime
            _ = RunLoop.current.run(mode: .default, before: .distantPast)
            pictures.arrive(at: index)
            screen.frame(size, scale: scale, time: time)
            changed.animating = time < animated + Self.frameTime
            changed.state = screen.runtime.changeCount != changes
            changed.rows = rowsChanged()
            let seen = CheckFrame(data: data, step: step, index: index, items: items(), changed: changed, screen: screen)
            views = seen.items.count
            for kind in kinds { findings += kind.see(seen) }
            index += 1
            return true
        }

        func finish() {
            for kind in kinds { findings += kind.finish() }
        }

        private func scroll(_ list: Element, by distance: CGFloat, into changed: inout CheckFrame.Changes) {
            let horizontal = list.kind == .hscroll
            let previous = horizontal ? list.scrollOffset.x : list.scrollOffset.y
            let upper = horizontal ? max(0, list.contentSize.width - list.frame.width) : list.maxScrollOffset
            let next = max(0, min(upper, previous + distance))
            screen.apply(ScrollStep(targetID: list.style.id, axis: horizontal ? .horizontal : .vertical, newOffset: next, consumed: next - previous), to: list)
            changed.scrolled[ObjectIdentifier(list)] = horizontal ? CGPoint(x: next - previous, y: 0) : CGPoint(x: 0, y: next - previous)
        }

        private func rowsChanged() -> Bool {
            guard screen.runtime.changeCount != changes else { return false }
            changes = screen.runtime.changeCount
            var changed = false
            func visit(_ e: Element) {
                if e.kind == .forEach {
                    let keys = e.isLazy ? screen.runtime.rowKeys(e) : e.children.map { $0.locals.last ?? .null }
                    if let before = rows.updateValue(keys, forKey: ObjectIdentifier(e)), before != keys { changed = true }
                }
                e.children.forEach(visit)
            }
            if let root = screen.runtime.root { visit(root) }
            return changed
        }

        private func scroller() -> Element? {
            var best: (element: Element, area: CGFloat)?
            func visit(_ e: Element) {
                if e.kind.isScroll, !e.isPager {
                    let area = e.frame.width * e.frame.height
                    if area > best?.area ?? 0 { best = (e, area) }
                }
                e.children.forEach(visit)
            }
            if let root = screen.runtime.root { visit(root) }
            return best?.element
        }

        private func items() -> [CheckItem] {
            var items: [CheckItem] = []
            let sites = screen.runtime.document.symbols?.nodeSites
            func visit(_ e: Element, parent: Int?, scrollers: [ObjectIdentifier], path: String) {
                var next = parent, path = path
                if !e.kind.isTransparent {
                    let origin = screen.window(e).apply(CGPoint.zero)
                    path = e.style.id.isEmpty ? (path.isEmpty ? "\(e.kind)" : "\(path)/\(e.kind)") : e.style.id
                    if let row = e.locals.last?.asInt, e.layoutParent?.kind == .list { path += "[\(row)]" }
                    next = items.count
                    items.append(CheckItem(element: e, name: path, line: sites?[e.node]?.line ?? 0, origin: origin, size: e.frame.size, parent: parent, scrollers: scrollers))
                }
                let inner = e.kind.isScroll ? scrollers + [ObjectIdentifier(e)] : scrollers
                for child in e.children { visit(child, parent: next, scrollers: inner, path: path) }
            }
            if let root = screen.runtime.root { visit(root, parent: nil, scrollers: [], path: "") }
            return items
        }
    }
}
#endif

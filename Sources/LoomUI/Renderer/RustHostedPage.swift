#if os(Linux) || os(Windows)
import CLoomBridge
import Foundation
import LoomBridge
import LoomCore

final class RustHostedPage {
    static var isOn = ProcessInfo.processInfo.environment["TG_RUST_UI_PAGES"] == "1"
    private static var pages: [UInt64: Unowned] = [:], lastHost: UInt64 = 0
    private struct Unowned { weak var page: RustHostedPage? }
    private struct Opening: Equatable { let runtime: ObjectIdentifier, theme: Int, isDark: Bool, locale: String }
    private struct Surface: Equatable { let size: CGSize, scale: Double, flags: Int }

    private let host: UInt64
    private var page: LoomBridgeObject?, opening: Opening?, surface: Surface?
    private weak var runtime: LoomRuntime?
    private var type: Typesetter?
    private(set) var reason: String?, isMoving = false, deadline = Double.infinity

    var handle: UInt64? { page?.id }

    init() {
        Self.lastHost += 1
        host = Self.lastHost
        Self.pages[host] = Unowned(page: self)
    }

    deinit {
        runtime?.setRustSync(false)
        Self.pages[host] = nil
    }

    static func refusal(_ document: Document, _ runtime: LoomRuntime) -> String? {
        if !document.sources.isEmpty { return "sources" }
        if runtime.hasHandler("loadMore") { return "loadMore" }
        if runtime.hasGeometryBindings || runtime.hasBusy || runtime.dropTargets { return "geometry, busy or drop target" }
        for node in document.nodes {
            switch node.kind {
            case .scroll, .hscroll: return "scrolling"
            case .textField, .searchField, .tokenField, .timePicker, .codeField, .keyEntry: return "field"
            case .particles: return "particles"
            case .media: return "media"
            default: break
            }
            if node.props.contains(where: { $0.key == .onChangeOf || $0.key == .onAppear || $0.key == .onDisappear || $0.key == .particles }) {
                return "change or appearance handler"
            }
        }
        return nil
    }

    func update(_ runtime: LoomRuntime, palette: Palette, type: Typesetter, trust: LoomTrust, size: CGSize, scale: Double, flags: Int) -> Bool {
        self.type = type
        let next = Opening(runtime: ObjectIdentifier(runtime), theme: palette.identity, isDark: palette.isDark, locale: runtime.environment?.localized("Language.Name") ?? "")
        let nextSurface = Surface(size: size, scale: scale, flags: flags)
        if next != opening {
            opening = next
            self.runtime = runtime
            return open(runtime, palette, trust, nextSurface)
        }
        guard let page else { return false }
        runtime.deferFlushForRust()
        let events = runtime.takeRustEvents()
        if events.isEmpty, nextSurface == surface, !isMoving, deadline > Date().timeIntervalSince1970 { return true }
        surface = nextSurface
        let packet = Self.packet(.list([.list(values(nextSurface)), .list([]), .list(events), .list([])]))
        reason = nil
        let answer = page.use { loom_page_advance($0, packet, packet.count) }
        guard answer.state == LOOM_BRIDGE_DONE else {
            reason = reason ?? "step refused"
            return false
        }
        return readMotion()
    }

    private func values(_ s: Surface) -> [Value] {
        [.double(Double(s.size.width)), .double(Double(s.size.height)), .double(Date().timeIntervalSince1970), .double(1), .double(s.scale), .int(s.flags), .null, .int(1)]
    }

    private func open(_ runtime: LoomRuntime, _ palette: Palette, _ trust: LoomTrust, _ surface: Surface) -> Bool {
        page = nil
        reason = nil
        self.surface = surface
        let document = [UInt8](runtime.document.withoutBehaviour().encoded())
        var colors: [String: Value] = [:]
        for (name, ink) in palette.colors { colors[name] = .list([ink.r, ink.g, ink.b, ink.a].map { .double(min(1, max(0, $0))) }) }
        runtime.setRustSync(true)
        let packet = Self.packet(.list([.list(values(surface)), .list(bindings(runtime, trust)), .list(runtime.slots.enumerated().map { .list([.int($0.offset), $0.element]) }), .record(colors), .null]))
        page = try? LoomBridgeObject(loom_page_open_hosted(document, document.count, UInt32(trust.rawValue), packet, packet.count, host, Self.ask))
        guard page != nil else {
            reason = reason ?? "open refused"
            return false
        }
        return readMotion()
    }

    private func readMotion() -> Bool {
        guard let page, let bytes = try? page.use({ loom_page_motion($0) }).bytes() else { return false }
        var reader = Reader(bytes: bytes)
        guard let moving = reader.number(1), let due = reader.number(8).map({ Double(bitPattern: $0) }) else { return false }
        isMoving = moving != 0
        deadline = due
        return true
    }

    private static let ask: @convention(c) (UInt64, UInt32, UInt64, Int) -> Void = { host, kind, request, length in
        var bytes = [UInt8](repeating: 0, count: length)
        guard loom_bridge_read(request, &bytes, length), let page = pages[host]?.page else { return }
        if kind == 4 {
            page.reason = String(decoding: bytes, as: UTF8.self)
        } else if let answer = page.answer(kind, Reader(bytes: bytes)) {
            _ = loom_page_answer(request, answer, answer.count)
        }
    }

    private func answer(_ kind: UInt32, _ request: Reader) -> [UInt8]? {
        var request = request
        switch kind {
        case 0:
            guard let width = request.number(8).map({ Double(bitPattern: $0) }), request.number(8) != nil, let type,
                  let rows = request.rows(), let made = Element.detached(rows, vectors: [], contentOnly: true) else { return nil }
            let maxWidth: CGFloat = width.isFinite ? CGFloat(width) : .greatestFiniteMagnitude
            return withExtendedLifetime(made.ancestors) {
                var out = Self.packet(type.measureText(made.element, maxWidth: maxWidth))
                let broke = type.textBrokeLines(made.element)
                out[5] = 3
                out.append(broke == true ? 2 : broke == false ? 1 : 0)
                return out
            }
        case 1:
            guard let type, let rows = request.rows(), let made = Element.detached(rows, vectors: [], contentOnly: true) else { return nil }
            return withExtendedLifetime(made.ancestors) { Self.packet(type.imageSize(made.element)) }
        case 2:
            guard let name = request.text(), let args = request.values(), let value = runtime?.answer(function: name, args) else { return nil }
            return Self.packet(value)
        case 3:
            guard let code = request.number(1).map({ UInt8($0) }), let args = request.values(), let value = runtime?.answer(builtin: code, args) else { return nil }
            return Self.packet(value)
        default: return nil
        }
    }

    private func bindings(_ runtime: LoomRuntime, _ trust: LoomTrust) -> [Value] {
        runtime.document.functions.flatMap { name in
            runtime.functions(named: name).filter { trust.allows($0.access) }.map { f in
                .list([.string(name), .int(Int(f.kind.rawValue)), .int(Int(f.access.rawValue)), .int(f.arity.lowerBound), .int(f.arity.upperBound)])
            }
        }
    }

    private static func packet(_ size: CGSize) -> [UInt8] { packet(.list([.double(Double(size.width)), .double(Double(size.height))])) }

    private static func packet(_ value: Value) -> [UInt8] {
        var out: [UInt8] = [76, 80, 73, 49]
        append(value, to: &out)
        return out
    }

    private static func append(_ number: UInt64, _ width: Int, to out: inout [UInt8]) {
        for shift in stride(from: 0, to: width * 8, by: 8) { out.append(UInt8(truncatingIfNeeded: number >> shift)) }
    }

    private static func append(_ text: String, to out: inout [UInt8]) {
        append(UInt64(text.utf8.count), 4, to: &out)
        out.append(contentsOf: text.utf8)
    }

    private static func append(_ value: Value, to out: inout [UInt8]) {
        switch value {
        case .null: out.append(0)
        case let .bool(flag): out.append(flag ? 2 : 1)
        case let .int(number): out.append(3); append(UInt64(bitPattern: Int64(number)), 8, to: &out)
        case let .double(number): out.append(4); append(number.bitPattern, 8, to: &out)
        case let .string(text): out.append(5); append(text, to: &out)
        case let .list(items):
            out.append(6); append(UInt64(items.count), 4, to: &out)
            for item in items { append(item, to: &out) }
        case let .record(record):
            out.append(7); append(UInt64(record.count), 4, to: &out)
            for i in record.values.indices { append(record.keys[i], to: &out); append(record.values[i], to: &out) }
        case let .spans(parsed): append(parsed.asValueList(), to: &out)
        }
    }

    private struct Reader {
        let bytes: [UInt8]
        var at = 0

        mutating func number(_ width: Int) -> UInt64? {
            guard width <= bytes.count - at else { return nil }
            var result: UInt64 = 0
            for i in 0..<width { result |= UInt64(bytes[at + i]) << (8 * UInt64(i)) }
            at += width
            return result
        }

        mutating func text() -> String? {
            guard let n = number(4).map(Int.init), n <= bytes.count - at else { return nil }
            defer { at += n }
            return String(decoding: bytes[at..<at + n], as: UTF8.self)
        }

        mutating func values() -> [Value]? {
            guard let n = number(4) else { return nil }
            var items: [Value] = []
            for _ in 0..<n {
                guard let item = value() else { return nil }
                items.append(item)
            }
            return items
        }

        mutating func value() -> Value? {
            switch number(1) {
            case 0: return .null
            case 1: return .bool(false)
            case 2: return .bool(true)
            case 3: return number(8).map { .int(Int(Int64(bitPattern: $0))) }
            case 4: return number(8).map { .double(Double(bitPattern: $0)) }
            case 5: return text().map { .string($0) }
            case 6: return values().map { .list($0) }
            case 7:
                guard let n = number(4) else { return nil }
                var fields: [String: Value] = [:]
                for _ in 0..<n {
                    guard let key = text(), let item = value() else { return nil }
                    fields[key] = item
                }
                return .record(fields)
            default: return nil
            }
        }

        mutating func rows() -> [LoomElementRow]? {
            var rows: [LoomElementRow] = []
            while at < bytes.count {
                guard let kind = number(1).flatMap({ NodeKind(rawValue: UInt8($0)) }), let n = number(4) else { return nil }
                var properties: [(PropKey, Value)] = []
                for _ in 0..<n {
                    guard let code = number(2), let item = value() else { return nil }
                    if let key = PropKey(rawValue: UInt16(code)) { properties.append((key, item)) }
                }
                rows.append(LoomElementRow(kind: kind, properties: properties))
            }
            return rows
        }
    }
}
#endif

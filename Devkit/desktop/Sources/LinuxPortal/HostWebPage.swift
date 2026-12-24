import CLoomHost
import Foundation
import PlatformServices

public struct HostWebOption {
    public let title: String
    public let isEnabled: Bool
    public let isHeader: Bool
    public let isChecked: Bool

    init(_ values: [String: Any]) {
        title = values["title"] as? String ?? ""
        isEnabled = values["enabled"] as? Bool ?? true
        isHeader = values["header"] as? Bool ?? false
        isChecked = values["checked"] as? Bool ?? false
    }
}

public struct HostWebField: Equatable {
    public let caret: CGRect
    public let fontSize: Double
    public let ink: [Double]
    public let paper: [Double]
    public let isSecret: Bool

    init(_ values: [String: Any]) {
        func number(_ name: String) -> Double { (values[name] as? NSNumber)?.doubleValue ?? 0 }
        func color(_ name: String, _ fallback: [Double]) -> [Double] {
            let text = values[name] as? String ?? "", parts = text.split { !"0123456789.".contains($0) }.compactMap { Double($0) }
            guard text.hasPrefix("rgb"), parts.count >= 3 else { return fallback }
            return parts.prefix(3).map { $0 / 255 } + [parts.count > 3 ? parts[3] : 1]
        }
        caret = CGRect(x: number("x"), y: number("y"), width: 1, height: number("height"))
        fontSize = number("size")
        ink = color("color", [0, 0, 0, 1])
        paper = color("fill", [1, 1, 1, 1])
        isSecret = values["secret"] as? Bool ?? false
    }
}

public protocol HostWebPane: PlatformHost {
    var page: HostWebPage? { get set }
    func offer(_ options: [HostWebOption], over area: CGRect, chosen: @escaping (Int?) -> Void)
    func withdrawOptions()
}

public final class HostWebPage {
    private struct Place: Equatable {
        let width: Int
        let height: Int
        let scale: Double
    }

    private static let step = 40.0

    public private(set) var picture: UInt32?
    public private(set) var cursor: UInt32 = 0
    public private(set) var field: HostWebField?
    public private(set) var composed = ""
    private(set) var id: UInt32 = 0
    let pane: HostWebPane?
    var handler: (String, [String: Any]) -> Void = { _, _ in }
    private var place: Place?
    private var scale = 1.0
    private var heldButton: UInt32?

    init(_ options: [String: Any], pane: HostWebPane?) {
        self.pane = pane
        id = HostWebEngine.shared.open(self, options)
        pane?.page = self
    }

    @discardableResult
    func send(_ action: String, _ values: [String: Any] = [:]) -> Bool { HostWebEngine.shared.send(action, page: id, values) }

    public func show(in _: UInt32, area: CGRect, clip _: CGRect) {
        guard let width = pane?.bounds.width, width > 0 else { return }
        let next = Place(width: Int(area.width.rounded()), height: Int(area.height.rounded()), scale: Double(area.width / width))
        guard next != place, next.width > 0, next.height > 0 else { return }
        place = next
        scale = next.scale
        send("size", ["width": next.width, "height": next.height, "scale": next.scale])
    }

    public func hide() {
        guard place != nil else { return }
        place = nil
        send("hide")
    }

    public func sizeChanged() { handler("resized", [:]) }

    func draw() {
        let shown = picture ?? loom_image_create()
        picture = shown
        if loom_webkit_show(id, shown) { loom_host_redraw() }
        send("shown")
    }

    func receive(_ event: String, _ values: [String: Any]) {
        switch event {
        case "cursor": cursor = ["link": 1, "text": 2][values["shape"] as? String ?? ""] ?? 0
        case "field":
            field = (values["field"] as? [String: Any]).map(HostWebField.init)
            if field == nil { composed = "" }
            loom_host_redraw()
        case "options": offer(values)
        case "copied": loom_host_copy(values["text"] as? String ?? "")
        default: handler(event, values)
        }
    }

    private func offer(_ values: [String: Any]) {
        let options = (values["entries"] as? [[String: Any]] ?? []).map(HostWebOption.init)
        guard !options.isEmpty, let pane else {
            pane?.withdrawOptions()
            if !options.isEmpty { send("choose") }
            return
        }
        func side(_ name: String) -> Double { ((values[name] as? NSNumber)?.doubleValue ?? 0) / scale }
        loom_webkit_hold(id, true)
        pane.offer(options, over: CGRect(x: side("x"), y: side("y"), width: side("width"), height: side("height"))) { [weak self, id] index in
            loom_webkit_hold(id, false)
            self?.send("choose", index.map { ["index": $0] } ?? [:])
        }
    }

    public func compose(_ text: String) {
        composed = text
        loom_host_redraw()
    }

    public func commit(_ text: String) {
        compose("")
        if !text.isEmpty { send("commit", ["text": text]) }
    }

    public func insert(_ text: String) {
        compose("")
        if !text.isEmpty { send("insert", ["text": text]) }
    }

    public func mouse(_ kind: UInt32, at point: CGPoint, button: UInt32, clicks: UInt32, modifiers: UInt32) {
        let buttons: [UInt32] = [1, 3, 2, 8]
        if kind == 1 { heldButton = Int(button) < buttons.count ? buttons[Int(button)] : 1 }
        var values: [String: Any] = ["kind": Int(kind), "x": Double(point.x) * scale, "y": Double(point.y) * scale, "clicks": Int(clicks), "modifiers": Int(modifiers & 15)]
        values["button"] = Int(heldButton ?? 1)
        values["held"] = heldButton != nil
        send("pointer", values)
        if kind == 2 { heldButton = nil }
    }

    public func scroll(at point: CGPoint, dx: Double, dy: Double, modifiers: UInt32) {
        send("wheel", ["x": Double(point.x) * scale, "y": Double(point.y) * scale, "dx": -dx * scale / Self.step, "dy": -dy * scale / Self.step, "modifiers": Int(modifiers & 15)])
    }

    public func focus(step: Int32 = 0) {
        loom_webkit_focus(id) { page, flags, name, text in
            HostWebEngine.shared.type(page, flags: flags, name: String(cString: name), text: String(cString: text))
        }
        send("focus", ["value": true])
        guard step != 0 else { return }
        for down in [true, false] { send("key", ["key": "tab", "text": "", "modifiers": step < 0 ? 1 : 0, "down": down]) }
    }

    public func unfocus() {
        loom_webkit_focus(id, nil)
        composed = ""
        send("focus", ["value": false])
    }

    func key(_ name: String, text: String, flags: UInt32) {
        let isDown = flags & 16 != 0
        if isDown, text.isEmpty, name.count == 1, flags & 14 == 0 { return }
        if isDown, !text.isEmpty, !composed.isEmpty { compose("") }
        if flags & 15 == 2, ["c", "v", "x"].contains(name) {
            guard isDown else { return }
            if name != "v" { send("copy", ["cuts": name == "x"]) } else if !text.isEmpty { send("insert", ["text": text]) }
            return
        }
        send("key", ["key": name, "text": text, "modifiers": Int(flags & 15), "down": isDown])
    }

    func end() {
        (field, composed) = (nil, "")
        pane?.withdrawOptions()
        handler("crashed", [:])
    }

    func close() {
        guard id != 0 else { return }
        handler = { _, _ in }
        pane?.withdrawOptions()
        HostWebEngine.shared.close(id)
        id = 0
        pane?.page = nil
        pane?.removeFromSuperview()
        if let picture { loom_image_close(picture) }
        picture = nil
    }
}

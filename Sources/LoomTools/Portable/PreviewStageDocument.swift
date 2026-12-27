import Foundation
import LoomCore

struct PreviewStageState: Equatable {
    struct Note: Equatable {
        let label: String, target: CGRect
        var text: String { "\(label) · " + String(format: "%.0f × %.0f", target.width, target.height) }
    }

    var preset: LoomPreviewDevicePreset = .fit
    var zoom: CGFloat = 1 { didSet { zoom = PreviewStageLayout.zoom(zoom) } }
    var previewWidth: CGFloat? { didSet { preset = PreviewStageLayout.preset(forWidth: previewWidth, current: preset) ?? preset } }
    var title = "Preview"
    var size = CGSize.zero
    var inspecting = false
    var optionHeld = false
    var note: Note?
    var performance: String?

    var picking: Bool { inspecting || optionHeld }
    var layout: PreviewStageLayout { PreviewStageLayout(bounds: size, preset: preset, previewWidth: previewWidth, zoom: zoom) }

    enum Outcome: Equatable {
        case none, hover(CGPoint?), pick(CGPoint)
    }

    func handle(_ event: String, _ args: [Value]) -> Outcome {
        let preview = layout.preview
        var point: CGPoint?
        if let x = args.first?.asDouble, let y = args.last?.asDouble {
            let inside = CGPoint(x: x / zoom, y: y / zoom)
            if preview.contains(inside) { point = inside }
        }
        switch event {
        case "hover": return .hover(point)
        case "leave": return .hover(nil)
        case "pick": return point.map { .pick($0) } ?? .none
        default: return .none
        }
    }

    func values(dark: Bool) -> [(String, Value)] {
        let layout = layout, style = preset.frameStyle, framed = style != .none, panel = style == .floatingPanel
        func hex(_ color: EditorDesignPalette.ColorValue, _ alpha: Double = 1) -> Value { .string(CodeEditorInk.hex(color, alpha: alpha)) }
        func record(_ fields: [(String, CGFloat)]) -> [String: Value] { Dictionary(uniqueKeysWithValues: fields.map { ($0.0, .double($0.1)) }) }
        func box(_ rect: CGRect, _ text: String) -> Value {
            .record(record([("x", rect.minX), ("y", rect.minY), ("width", rect.width), ("height", rect.height)]).merging(["text": .string(text)]) { $1 })
        }
        var dots = ""
        for y in stride(from: 0, to: framed ? Int(size.height) : 0, by: 18) {
            for x in stride(from: 0, to: Int(size.width), by: 18) { dots += "M\(x) \(y)h1v1h-1z" }
        }
        var label = Value.null
        if let note {
            let origin = CGPoint(x: layout.stage.minX + layout.body.minX + note.target.minX * zoom, y: layout.stage.minY + layout.body.minY + note.target.minY * zoom)
            let target = CGRect(origin: origin, size: CGSize(width: note.target.width * zoom, height: note.target.height * zoom))
            let text = note.text, width = CGFloat(text.count + 4) * 6.5
            label = box(PreviewStageLayout.inspectorLabel(size: CGSize(width: width, height: 20), target: target, in: size), text)
        }
        let look: [String: Value] = ["plate": hex(EditorDesignPalette.canvasBackground(dark: dark)), "dotInk": hex(EditorDesignPalette.muted(dark: dark), dark ? 0.16 : 0.22),
                                     "chrome": hex(EditorDesignPalette.chromeBackground(dark: dark)), "rule": hex(EditorDesignPalette.separator(dark: dark)),
                                     "titleInk": hex(EditorDesignPalette.secondary(dark: dark)),
                                     "edge": framed ? hex(EditorDesignPalette.separator(dark: dark), dark ? 0.9 : 0.95) : "#00000000",
                                     "shade": .double(framed ? (dark ? 0.45 : 0.16) : 0), "blur": .double(panel || style == .widget ? 18 : 10),
                                     "title": .string(title), "framed": .bool(framed), "lights": .bool(panel), "pointer": .string(inspecting ? "crosshair" : "arrow")]
        let frame = record([("x", layout.stage.minX), ("y", layout.stage.minY), ("width", layout.stage.width), ("height", layout.stage.height),
                            ("header", layout.header.height), ("bodyWidth", layout.body.width), ("bodyHeight", layout.body.height), ("radius", layout.corner),
                            ("bodyRadius", layout.header.height == 0 ? layout.corner : 0), ("headerRadius", panel ? 14 : 10), ("inset", panel ? 58 : 12)])
        let measure = performance.map { box(PreviewStageLayout.performanceLabel(width: (CGFloat($0.count) * 6.2).rounded(.up), in: size), $0) }
        return [("dots", .string(dots)), ("look", .record(look)), ("frame", .record(frame)), ("picking", .bool(picking)), ("note", label), ("measure", measure ?? .null)]
    }
}

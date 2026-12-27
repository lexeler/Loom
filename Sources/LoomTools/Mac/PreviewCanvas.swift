import AppKit
import LoomCore
@_spi(LoomTools) import LoomUI

extension LoomEditorView: LoomConsentSubject {}

final class EditorTree {
    let host = LoomChromeHostView(source: EditorChromeDocuments.elementTree)
    weak var preview: LoomView? {
        didSet { if preview !== oldValue { state = EditorTreeState(); reload() } }
    }
    var onSelect: ((Element?) -> Void)?
    private var state = EditorTreeState()
    var visible = false { didSet { reload() } }
    private var pending = false
    var selected: Element? { state.selected }
    var rows: [String] { state.labels }

    init() {
        host.loomView.routesKeys = true
        host.onEmit = { [weak self] name, args in self?.receive(name, args) }
        host.onType = { [weak self] text in self?.receive("type", [.string(text)]) }
    }

    func setNeedsReload() {
        guard visible, !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.pending = false
            self?.reload()
        }
    }

    func reload() {
        guard visible else { return }
        let runtime = preview?.runtime
        state.load(root: runtime?.root, generation: runtime?.hierarchyGeneration, scrolls: CGFloat(state.rows.count) * 22 > host.bounds.height)
        show(scrolling: true)
    }

    func reveal(_ e: Element) {
        state.reveal(e)
        show(scrolling: true)
    }

    private func show(scrolling: Bool, onlySelection: Bool = false) {
        let values = onlySelection ? [("selected", state.selectedRow)] : state.values(frame: { preview?.renderedFrame($0) ?? $0.frame }, layers: EditorTree.layerCount)
        for (name, value) in values { host.set(name, value) }
        host.flush()
        if scrolling {
            host.loomView.runtime.handle("showSelected")
            host.flush()
        }
    }

    private func receive(_ name: String, _ args: [Value]) {
        guard name != "pass" else { return host.loomView.passEvent() }
        let before = state.selected
        state.handle(name, args)
        let moves = ["select", "type"].contains(name) || args == ["up"] || args == ["down"]
        show(scrolling: name == "key" || name == "type", onlySelection: moves)
        if state.selected !== before { onSelect?(state.selected) }
    }

    static func layerCount(_ layer: CALayer) -> Int {
        1 + (layer.sublayers ?? []).reduce(0) { $0 + layerCount($1) }
    }

    static func layerCount(_ e: Element) -> Int {
        if let layer = e.renderObject as? CALayer { return layerCount(layer) }
        return e.children.reduce(0) { $0 + layerCount($1) }
    }
}

final class PreviewCanvas: NSView {
    let host = LoomChromeHostView(source: EditorChromeDocuments.previewStage)
    var onHover: ((CGPoint?) -> Void)?
    var onPick: ((CGPoint) -> Void)?
    var stage = PreviewStageState() {
        didSet {
            guard stage != oldValue else { return }
            needsLayout = true
            if oldValue.picking, !stage.picking { onHover?(nil) }
        }
    }
    private let slot = FlippedStageView()
    private let zoomHost = FlippedStageView()
    private var eventMonitor: Any?

    var preview: LoomView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let preview { zoomHost.addSubview(preview) }
            needsLayout = true
        }
    }

    override var isFlipped: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        zoomHost.wantsLayer = true
        host.loomView.acceptsFocus = false
        slot.addSubview(zoomHost)
        host.loomView.media = { [slot] _, _ in LoomHostedControl(slot) }
        host.onEmit = { [weak self] name, args in self?.receive(name, args) }
        addSubview(host)
        eventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .mouseMoved, .leftMouseDown]) { [weak self] event in
            self?.stage.optionHeld = event.modifierFlags.contains(.option)
            self?.layoutSubtreeIfNeeded()
            return event
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { eventMonitor.map(NSEvent.removeMonitor) }

    @available(macOS 10.14, *)
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsLayout = true
    }

    override func layout() {
        super.layout()
        stage.size = bounds.size
        host.frame = bounds
        for (name, value) in stage.values(dark: effectiveAppearance.loomIsDark) { host.set(name, value) }
        host.flush()
        zoomHost.frame = slot.bounds
        zoomHost.bounds = stage.layout.bodyBounds
        preview?.frame = stage.layout.preview
    }

    private func receive(_ name: String, _ args: [Value]) {
        switch stage.handle(name, args) {
        case let .hover(point): onHover?(point)
        case let .pick(point): onPick?(point)
        case .none: break
        }
    }

    func previewPoint(fromWindowPoint windowPoint: CGPoint) -> CGPoint? {
        guard let preview else { return nil }
        let point = preview.convert(windowPoint, from: nil)
        return preview.bounds.contains(point) ? point : nil
    }

    func windowRect(fromPreviewRect rect: CGRect) -> NSRect {
        zoomHost.convert(rect, to: nil)
    }
}

private final class FlippedStageView: NSView {
    override var isFlipped: Bool { true }
}

extension LoomPreviewSheet {
    static func render(_ candidates: [Candidate], output: URL? = nil, make: (Candidate) throws -> LoomDeveloperSession) throws -> Row {
        try assemble(candidates, output: output, capture: { _, candidate, pixels in
            try LoomView.withSoftwareSnapshot {
                let session = try make(candidate)
                try session.playScenario()
                let view = session.view, size = view.bounds.size
                guard PreviewSheetLayout.fits(size, scale: candidate.scale, after: pixels),
                      let image = view.snapshotImage(scale: candidate.scale, drawsNativeControls: true) else {
                    throw LoomToolError("Preview exceeds 16 megapixels or cannot render")
                }
                return CapturedTile(image: image, pixels: .init(width: image.width, height: image.height), label: tileLabel(for: candidate, size: size), rows: view.inspectionRows())
            }
        }, compose: { tiles, layout in
            guard let canvas = CGContext(data: nil, width: layout.width, height: layout.height, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw LoomToolError("Could not allocate preview sheet")
            }
            canvas.setFillColor(CGColor(gray: 0.14, alpha: 1))
            canvas.fill(CGRect(x: 0, y: 0, width: layout.width, height: layout.height))
            NSGraphicsContext.saveGraphicsState()
            defer { NSGraphicsContext.restoreGraphicsState() }
            NSGraphicsContext.current = NSGraphicsContext(cgContext: canvas, flipped: false)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byTruncatingTail
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white, .paragraphStyle: paragraph]
            for (index, tile) in tiles.enumerated() {
                (tile.label as NSString).draw(in: layout.label(index), withAttributes: attributes)
                canvas.draw(tile.image, in: layout.picture(index))
            }
            return canvas.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
        })
    }
}

extension LoomTheme {
    public var exported: [String: Any] {
        var colors: [String: String] = [:]
        if let srgb = CGColorSpace(name: CGColorSpace.sRGB) {
            for (name, color) in self.colors {
                guard let c = color.converted(to: srgb, intent: .defaultIntent, options: nil), let p = c.components, p.count >= 3 else { continue }
                colors[name] = LoomThemeArtifact.hex(p)
            }
        }
        return LoomThemeArtifact.exported(colors: colors, fontSizes: fontSizes, isDark: isDark)
    }

    public static func exportThemes(_ themes: [(name: String, theme: LoomTheme)], to directory: URL, imageNames: [String]) {
        let lookup = themes.first?.theme.images
        let png: ((String) -> Data?)? = lookup.map { lookup in
            { name in
                guard let image = lookup(name) else { return nil }
                return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            }
        }
        LoomThemeArtifact.export(themes.map { ($0.name, $0.theme.exported) }, to: directory, imageNames: imageNames, png: png)
    }

    public static func importThemes(from directory: URL) -> [(name: String, theme: LoomTheme)] {
        let images = directory.appendingPathComponent("images")
        var cache: [String: CGImage?] = [:]
        let lookup: (String) -> CGImage? = { name in
            if let hit = cache[name] { return hit }
            let image = NSImage(contentsOf: images.appendingPathComponent(name + ".png")).flatMap { img -> CGImage? in
                var rect = CGRect(origin: .zero, size: img.size)
                return img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
            }
            cache[name] = image
            return image
        }
        let systemSymbols = ProcessInfo.processInfo.environment["LOOM_SHOT_SYMBOLS"] == "1"
        return LoomThemeArtifact.themes(in: directory).map { name, exported in
            var theme = exported
            let colors = theme.colors
            var symbols = [String: CGImage]()
            theme.images = { key in
                guard systemSymbols else { return lookup(key) }
                if let existing = symbols[key] { return existing }
                guard #available(macOS 11.0, *), let symbol = LoomPreviewSymbol.parse(key),
                      let image = NSImage(systemSymbolName: symbol.name, accessibilityDescription: nil)?.withSymbolConfiguration(.init(pointSize: symbol.size, weight: .regular)) else { return lookup(key) }
                let color = colors[symbol.color].flatMap(NSColor.init(cgColor:)) ?? .gray
                let tinted = NSImage(size: image.size, flipped: false) { rect in
                    image.draw(in: rect)
                    color.setFill()
                    rect.fill(using: .sourceIn)
                    return true
                }
                let result = rasterize(tinted, scale: 2)
                symbols[key] = result
                return result
            }
            return (name, theme)
        }
    }

    static func rasterize(_ image: NSImage, scale: CGFloat) -> CGImage? {
        let width = Int((image.size.width * scale).rounded(.up)), height = Int((image.size.height * scale).rounded(.up))
        guard (1...1024).contains(width), (1...1024).contains(height),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        image.draw(in: CGRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    public static func exportedImageNames(in directory: URL) -> [String] {
        LoomThemeArtifact.exportedImageNames(in: directory)
    }
}

#if (DEBUG || LOOM_BENCH) && os(macOS)
import AppKit
import LoomCore

public enum LoomHeadless {
    public static let enabled = LoomGPUICaptureRuntimePlan.isHeadlessEnabled(ProcessInfo.processInfo.environment[LoomGPUICaptureRuntimePlan.headlessEnvKey])
    public static let scale: CGFloat = LoomGPUICaptureRuntimePlan.defaultScale
    public static let frame = LoomGPUICaptureRuntimePlan.defaultFrame
    private static let device = MTLCreateSystemDefaultDevice()
    private static let queue = device?.makeCommandQueue()

    public static func start() {
        guard enabled else { return }
        LoomFrameClock.assumeVisible = true
        LoomFrameClock.benchRate = LoomGPUICaptureRuntimePlan.defaultBenchRate
    }

    private static let dump = ProcessInfo.processInfo.environment[LoomGPUICaptureRuntimePlan.dumpEnvKey].map { URL(fileURLWithPath: $0) }

    public static func image(of window: NSWindow) -> CGImage? {
        guard let root = window.contentView?.layer else { return nil }
        window.displayIfNeeded()
        display(root)
        CATransaction.flush()
        let mirrored = LoomGPUIHost.surface(for: window)?.showsFrames == true ? mirrored(root) : nil
        if LoomGPUIHost.enabled, mirrored == nil { return nil }
        if mirrored != nil { record(window, root) }
        return composed(window, below: mirrored, layers: layers(root, masked: true))
    }

    private static func display(_ layer: CALayer) {
        layer.displayIfNeeded()
        layer.sublayers?.forEach(display)
    }

    private static func composed(_ window: NSWindow, below: CGImage?, layers: CGImage?) -> CGImage? {
        guard let content = window.contentView, let layers else { return nil }
        let bounds = CGRect(origin: .zero, size: content.bounds.size)
        let frame = GPUICapturePlan.compositionFrame(windowSize: window.frame.size, boundsSize: bounds.size)
        return LoomRaster.image(in: frame, scale: scale, flipped: false, space: LoomRasterSpace.sRGB) { context in
            context.setFillColor(window.backgroundColor.cgColor)
            context.fill(frame)
            if let below { context.draw(below, in: bounds) }
            context.draw(layers, in: bounds)
        }
    }

    private static func pixels(_ size: CGSize) -> (width: Int, height: Int) {
        let sized = GPUICapturePlan.pixelSize(for: size, scale: scale)
        return (sized.width, sized.height)
    }

    private static func layers(_ root: CALayer, masked: Bool) -> CGImage? {
        guard #available(macOS 10.14, *) else { return nil }
        let side = pixels(root.bounds.size)
        guard side.width > 0, side.height > 0, let device, let queue, let copy = LoomLayerCopy(root, presentation: true)?.make() else { return nil }
        guard let texture = LoomElementCapture.clearedTexture(width: side.width, height: side.height, mipmapped: false, device: device, queue: queue) else { return nil }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        copy.anchorPoint = .zero
        copy.position = .zero
        copy.transform = CATransform3DMakeScale(scale, scale, 1)
        if !masked { copy.mask = nil }
        let canvas = LoomGPUIPlainLayer()
        canvas.bounds = CGRect(x: 0, y: 0, width: side.width, height: side.height)
        canvas.anchorPoint = .zero
        canvas.addSublayer(copy)
        let renderer = CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: LoomRasterSpace.sRGB, kCARendererMetalCommandQueue: queue])
        renderer.submitCapture(canvas, flushAfterDetach: false)
        let stagingDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: side.width, height: side.height, mipmapped: false)
        stagingDescriptor.usage = .shaderRead
        stagingDescriptor.storageMode = .managed
        let rowBytes = LoomBitmap.rowBytes(side.width)
        guard let staging = device.makeTexture(descriptor: stagingDescriptor),
              let total = LoomTexturePixels.bufferSize(height: side.height, bytesPerRow: rowBytes),
              let drained = queue.makeCommandBuffer(),
              let blit = drained.makeBlitCommandEncoder() else { return nil }
        blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: side.width, height: side.height, depth: 1),
                  to: staging, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.synchronize(resource: staging)
        blit.endEncoding()
        drained.commit()
        drained.waitUntilCompleted()
        guard drained.status == .completed else { return nil }
        var pixels = [UInt8](repeating: 0, count: total)
        staging.getBytes(&pixels, bytesPerRow: rowBytes, from: MTLRegionMake2D(0, 0, side.width, side.height), mipmapLevel: 0)
        LoomTexturePixels.flipRowsVertically(&pixels, width: side.width, height: side.height, bytesPerRow: rowBytes)
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: side.width, height: side.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
                       space: LoomRasterSpace.sRGB, bitmapInfo: CGBitmapInfo(rawValue: LoomBitmap.bgra),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private static func mirrored(_ root: CALayer) -> CGImage? {
        let side = pixels(root.bounds.size)
        let mirror = GPUIMirror()
        mirror.resources.asynchronousPixels = .max
        let frame = mirror.frame(root: root, size: root.bounds.size, scale: scale, time: CACurrentMediaTime())
        guard let data = LoomGPUIRenderer.call(["render", side.width, side.height, Double(scale), frame.data]) as? Data,
              GPUICapturePlan.isValidMirrorPayload(byteCount: data.count, width: side.width, height: side.height),
              let provider = CGDataProvider(data: data as CFData) else {
            NSLog("Loom GPUI capture: the renderer refused %d bytes", frame.byteCount)
            return nil
        }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: side.width, height: side.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side.width * 4,
                       space: LoomRasterSpace.sRGB, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    private static func record(_ window: NSWindow, _ root: CALayer) {
        guard let dump else { return }
        if let image = composed(window, below: nil, layers: layers(root, masked: false)) {
            try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: dump.appendingPathComponent("same.png"))
        }
        var lines: [String] = []
        describe(root, depth: 0, kinds: GPUIMirror(), into: &lines)
        try? lines.joined(separator: "\n").write(to: dump.appendingPathComponent("tree.txt"), atomically: true, encoding: .utf8)
    }

    private static func describe(_ layer: CALayer, depth: Int, kinds: GPUIMirror, into lines: inout [String]) {
        guard GPUICapturePlan.shouldDescribe(isHidden: layer.isHidden, opacity: layer.opacity, depth: depth) else { return }
        lines.append(GPUICapturePlan.formatDescriptionLine(.init(
            depth: depth,
            typeName: "\(type(of: layer))",
            ownerName: layer.delegate.map { "\(type(of: $0))" },
            frame: layer.frame,
            kind: "\(kinds.classify(layer).kind)",
            backgroundHex: layer.backgroundColor.map { kinds.color($0) },
            contentsDescription: layer.contents.map { CFCopyTypeIDDescription(CFGetTypeID($0 as AnyObject)) as String? ?? "?" },
            clips: layer.masksToBounds,
            maskTypeName: layer.mask.map { "\(type(of: $0))" },
            flipped: layer.isGeometryFlipped,
            filtersText: layer.filters?.isEmpty == false ? "\(layer.filters ?? [])" : nil,
            blendText: layer.compositingFilter.map { "\($0)" },
            cornerRadius: layer.cornerRadius,
            opacity: layer.opacity,
            zPosition: layer.zPosition,
            animationKeys: layer.animationKeys()
        )))
        for child in layer.sublayers ?? [] { describe(child, depth: depth + 1, kinds: kinds, into: &lines) }
    }
}
#endif

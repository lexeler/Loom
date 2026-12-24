import Foundation
import LoomGeometry
import LoomCore
import QuartzCore

extension CALayer: LoomCaptureLayer {}

extension CARenderer: LoomCaptureRenderer {
    func commitCaptureTransaction() { CATransaction.commit() }
    func flushCaptureTransaction() { CATransaction.flush() }
    func beginCaptureFrame() { beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil) }
}

typealias LoomLayerCopyLimit = LoomCaptureLimit<CALayer>
typealias LoomLayerCopy = LoomCaptureTree<CALayer, LoomCapturedProperties>

extension LoomLayerCopy {
    static func filtersAlpha(_ layer: CALayer) -> Bool {
        LoomElementCapturePlan.filtersAlpha(layer) { ($0 as? LoomLayer)?.surface?.morphology != nil }
    }

    convenience init?(_ layer: CALayer, presentation: Bool, limit: LoomLayerCopyLimit? = nil) {
        self.init(layer, limit: limit) { LoomCapturedProperties($0, presentation: presentation) }
    }

    func make() -> CALayer {
        make { $0.make() }
    }
}

struct LoomCapturedProperties {
    private let kind: LoomCaptureNodeKind
    private let snapshot: LoomCapturePropertySnapshot<Any>
    #if (DEBUG || LOOM_BENCH) && os(macOS)
    private var blend: Any?
    #endif

    init?(_ layer: CALayer, presentation: Bool) {
        guard let classified = LoomCaptureNodePolicy.classify(
            isSkippedLayer: layer is CAReplicatorLayer || layer is CAEmitterLayer || layer is CAMetalLayer || layer is CATransformLayer,
            isShapeLayer: layer is CAShapeLayer,
            isGradientLayer: layer is CAGradientLayer
        ) else { return nil }
        let shown = presentation ? layer.presentation() ?? layer : layer
        let includeCornerCurve: Bool
        if #available(macOS 10.15, *) {
            includeCornerCurve = true
        } else {
            includeCornerCurve = false
        }
        kind = classified
        snapshot = LoomCapturePropertySnapshot(
            kind: classified,
            includeCornerCurve: includeCornerCurve,
            readValue: { shown.value(forKey: $0) },
            captureContents: {
                LoomCaptureNodePolicy.resolveContents(
                    shown.contents,
                    canReuse: {
                        let type = CFGetTypeID($0 as AnyObject)
                        return type == CGImage.typeID || type == IOSurfaceGetTypeID()
                    },
                    draw: { Self.drawn(layer) },
                    fallback: {
                        #if (DEBUG || LOOM_BENCH) && os(macOS)
                        return (layer as? TextLayer)?.gpuiText?.picture
                        #else
                        return nil
                        #endif
                    }
                )
            },
            readFilters: { layer.filters },
            copyFilter: { ($0 as? NSObject)?.copy() }
        )
        #if (DEBUG || LOOM_BENCH) && os(macOS)
        if LoomHeadless.enabled { blend = layer.compositingFilter }
        #endif
    }

    private static func drawn(_ layer: CALayer) -> CGImage? {
        let canvas = LoomCaptureCanvas(covering: layer.bounds.size, scale: layer.contentsScale)
        guard LoomShaderTextureSpec.valid(canvas.width, canvas.height), let ctx = LoomShaderState.context(canvas.width, canvas.height) else { return nil }
        ctx.concatenate(canvas.transform(for: layer.bounds))
        layer.draw(in: ctx)
        return ctx.makeImage()
    }

    func make() -> CALayer {
        let layer: CALayer
        switch kind {
        case .plain: layer = LoomShaderSource()
        case .shape: layer = LoomCapturedShape()
        case .gradient: layer = LoomCapturedGradient()
        }
        snapshot.apply(
            writeValue: { layer.setValue($1, forKey: $0) },
            writeContents: { layer.contents = $0 },
            writeFilters: { layer.filters = $0 }
        )
        #if (DEBUG || LOOM_BENCH) && os(macOS)
        if let blend { layer.compositingFilter = blend }
        #endif
        return layer
    }
}

private final class LoomCapturedShape: CAShapeLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

private final class LoomCapturedGradient: CAGradientLayer {
    override func action(forKey event: String) -> CAAction? { NSNull() }
}

enum LoomElementCapture {
    static let idle = LoomCaptureRendererCache<CARenderer>.idle
    private static var cache = LoomCaptureRendererCache<CARenderer>()
    static var renderersMade: Int { cache.renderersMade }

    private static func renderer(_ texture: MTLTexture, device: MTLDevice, queue: MTLCommandQueue) -> CARenderer {
        guard #available(macOS 10.14, *) else { return CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: LoomRasterSpace.sRGB]) }
        return cache.acquire(
            device: ObjectIdentifier(device),
            reuse: { $0.setDestination(texture) },
            make: { CARenderer(mtlTexture: texture, options: [kCARendererColorSpace: LoomRasterSpace.sRGB, kCARendererMetalCommandQueue: queue]) }
        )
    }

    static func releaseRenderer(on worker: DispatchQueue, after delay: Double = idle) {
        let request = cache.requestRelease()
        worker.asyncAfter(deadline: .now() + delay) { cache.release(request) }
    }

    static func clearedTexture(width: Int, height: Int, mipmapped: Bool, device: MTLDevice, queue: MTLCommandQueue) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: mipmapped)
        d.usage = [.shaderRead, .renderTarget]
        d.storageMode = .private
        guard let texture = device.makeTexture(descriptor: d), let clear = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
        guard let encoder = clear.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.endEncoding()
        clear.commit()
        return texture
    }

    static func texture(_ copy: LoomLayerCopy, width: Int, height: Int, scale: CGFloat, mipmapped: Bool, device: MTLDevice, queue: MTLCommandQueue) -> MTLTexture? {
        guard let texture = clearedTexture(width: width, height: height, mipmapped: mipmapped, device: device, queue: queue) else { return nil }
        let renderer = renderer(texture, device: device, queue: queue)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        renderer.submitCapture(canvas(copy.make(), layout: LoomCaptureCanvas(width: width, height: height, scale: scale)), flushAfterDetach: true)
        if LoomElementCapturePlan.shouldGenerateMipmaps(mipmapped: mipmapped, mipmapLevelCount: texture.mipmapLevelCount) {
            guard let buffer = queue.makeCommandBuffer(), let blit = buffer.makeBlitCommandEncoder() else { return nil }
            blit.generateMipmaps(for: texture)
            blit.endEncoding()
            buffer.commit()
        }
        return texture
    }

    static func canvas(_ root: CALayer, layout: LoomCaptureCanvas, origin: CGPoint = .zero) -> CALayer {
        let canvas = LoomShaderSource()
        canvas.anchorPoint = .zero
        canvas.frame = layout.frame
        canvas.sublayerTransform = CATransform3DMakeAffineTransform(layout.transform)
        root.anchorPoint = .zero
        root.position = .zero
        root.transform = CATransform3DIdentity
        root.opacity = 1
        root.isHidden = false
        let holder = LoomShaderSource()
        holder.anchorPoint = .zero
        holder.frame = layout.holder
        holder.bounds.origin = origin
        holder.isGeometryFlipped = true
        holder.addSublayer(root)
        canvas.addSublayer(holder)
        return canvas
    }
}

#if (DEBUG || LOOM_BENCH) && os(macOS)
  @objc private protocol EmitterBehaviorKind {
    @objc(type) var emitterBehaviorType: String { get }
  }

  extension GPUIParticleCurve {
    fileprivate static func all(of emitting: NSObject) -> [GPUIParticleCurve] {
      let behaviors = emitting.value(forKey: LoomParticleColors.behaviorsKey) as? [NSObject] ?? []
      return behaviors.compactMap { behavior in
        guard (behavior as AnyObject).emitterBehaviorType == "valueOverLife",
          let keyPath = behavior.value(forKey: "keyPath") as? String,
          let values = behavior.value(forKey: "values") as? [NSNumber]
        else { return nil }
        let locations = behavior.value(forKey: "locations") as? [NSNumber] ?? []
        return GPUIParticleCurve(
          keyPath: keyPath, values: values.map { CGFloat($0.doubleValue) },
          locations: locations.map { CGFloat($0.doubleValue) },
          additive: behavior.value(forKey: "additive") as? Bool ?? false)
      }
    }
  }

  extension CGImage: GPUIParticleTexture {}

  extension GPUIParticleSample where Image == CGImage {
    fileprivate init(_ emitter: CAEmitterLayer) {
      let rects = emitter.value(forKey: "emitterRects") as? [NSValue] ?? []
      self.init(
        position: emitter.emitterPosition, size: emitter.emitterSize,
        shape: emitter.emitterShape.rawValue,
        outline: emitter.emitterMode == .outline, rects: rects.map(\.rectValue),
        seed: UInt64(emitter.seed))
      let shared = GPUIParticleCurve.all(of: emitter)
      for cell in emitter.emitterCells ?? [] where cell.isEnabled {
        var input = GPUIParticleCell(
          birthRate: cell.birthRate, lifetime: cell.lifetime, lifetimeRange: cell.lifetimeRange,
          emitterBirthRate: emitter.birthRate, emitterLifetime: emitter.lifetime)
        input.velocity = cell.velocity
        input.velocityRange = cell.velocityRange
        input.longitude = cell.emissionLongitude
        input.range = cell.emissionRange
        input.acceleration = CGPoint(x: cell.xAcceleration, y: cell.yAcceleration)
        input.scale = cell.scale
        input.scaleRange = cell.scaleRange
        input.scaleSpeed = cell.scaleSpeed
        if let parts = cell.color?.converted(
          to: LoomRasterSpace.sRGB, intent: .defaultIntent, options: nil)?.components,
          parts.count >= 4
        {
          input.color = SIMD4(
            Double(parts[0]), Double(parts[1]), Double(parts[2]), Double(parts[3]))
        }
        input.colorRange = SIMD4(
          Double(cell.redRange), Double(cell.greenRange), Double(cell.blueRange),
          Double(cell.alphaRange))
        input.colorSpeed = SIMD4(
          Double(cell.redSpeed), Double(cell.greenSpeed), Double(cell.blueSpeed),
          Double(cell.alphaSpeed))
        input.curves = GPUIParticleCurve.all(of: cell)
        let image = cell.contents.flatMap {
          CFGetTypeID($0 as AnyObject) == CGImage.typeID ? ($0 as! CGImage) : nil
        }
        append(
          input, image: image, contentsScale: cell.contentsScale,
          velocity: CGFloat(emitter.velocity),
          scale: CGFloat(emitter.scale), curves: shared)
      }
    }
  }

  extension GPUIParticleSource {
    init(_ emitter: CAEmitterLayer) {
      self = GPUIParticleSample(emitter).source
    }
  }

  final class GPUIParticleEmitters {
    private let runs = GPUIParticleRuns<CAEmitterLayer, CGImage>()
    private var tints = GPUIParticleTintCache<CGImage>()

    func beginFrame() { runs.beginFrame() }

    func restarted() -> [ObjectIdentifier] {
      runs.restarted { emitter in
        let shown = emitter.presentation() ?? emitter
        return shown.emitterCells?.contains {
          $0.isEnabled && $0.birthRate * shown.birthRate > 0 && $0.lifetime * shown.lifetime > 0
        } ?? false
      }
    }

    func particles(of emitter: CAEmitterLayer, at time: Double) -> (
      images: [CGImage?], particles: [GPUIParticle], isLive: Bool
    ) {
      let now = CGFloat(emitter.convertTime(time, from: nil))
      return runs.particles(
        of: emitter, at: now, sample: GPUIParticleSample(emitter.presentation() ?? emitter))
    }

    func image(_ image: CGImage, tinted tint: UInt32) -> CGImage? {
      tints.image(image, tinted: tint) { masked in
        let channels = GPUIColor.channels(masked)
        guard
          let color = CGColor(
            colorSpace: LoomRasterSpace.sRGB, components: [channels.r, channels.g, channels.b, 1]),
          let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: 0, space: LoomRasterSpace.sRGB, bitmapInfo: LoomBitmap.bgra)
        else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.draw(image, in: rect)
        context.setBlendMode(.sourceIn)
        context.setFillColor(color)
        context.fill(rect)
        return context.makeImage()
      }
    }
  }
#endif

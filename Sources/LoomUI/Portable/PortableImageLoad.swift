#if LOOM_PORTABLE
import LoomCore

public final class LoomImageLoad {
    private let request = LoomImageRequestSlot<LoomPixelImage?>()
    private var arrivals = LoomSourceImageState<LoomPixelImage>()
    public let layer = SimpleLayer()
    public var didDisplay: ((LoomPixelImage) -> Void)? { didSet { noteDisplay() } }
    public var preventsCapture = false {
        didSet {
            layer.isHeldFromCapture = preventsCapture
            if preventsCapture != oldValue { clear() }
        }
    }
    public var image: LoomPixelImage? {
        get { layer.picture }
        set {
            layer.removeAnimation(forKey: "contents")
            layer.contents = newValue
            noteDisplay()
        }
    }

    public init() { layer.anchorPoint = .zero }

    public func noteDisplay() { if let image { didDisplay?(image) } }
    public func cancel() { request.cancel() }

    public func clear() {
        cancel()
        image = nil
    }

    public func load(_ start: (@escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest?) {
        request.load({ [weak self] update in
            guard let self else { return nil }
            let outer = (LoomImageLoad.loading, LoomImageLoad.offered)
            LoomImageLoad.loading = self
            LoomImageLoad.offered = nil
            defer { (LoomImageLoad.loading, LoomImageLoad.offered) = outer }
            return start(update)
        }) { [weak self] image, animated in
            guard let self else { return }
            if LoomImageLoad.loading === self, let image, image === LoomImageLoad.offered { return }
            arrive(image, animated: animated)
        }
    }

    private func arrive(_ image: LoomPixelImage?, animated: Bool) {
        switch arrivals.arrive(image, animated: animated && layer.contents != nil, holdsFirst: false) {
        case .held:
            return
        case .cleared:
            layer.removeAnimation(forKey: "contents")
        case let .shown(fade):
            if let fade {
                LoomHostedKeyframes.transition(["transition": "fade", "duration": .double(fade)], on: layer, key: "contents")
            } else {
                layer.removeAnimation(forKey: "contents")
            }
        }
        layer.contents = image
        noteDisplay()
    }

    static weak var loading: LoomImageLoad?
    static var offered: LoomPixelImage?

    public static var shownImage: LoomPixelImage? {
        guard let load = loading, let image = load.layer.picture else { return nil }
        offered = image
        return image
    }

    public static var rasterSpace: LoomColorSpace? {
        loading == nil ? nil : LoomRasterSpace.sRGB
    }
}
#endif

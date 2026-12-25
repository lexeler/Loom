#if LOOM_PORTABLE
import LoomCore

public final class LoomImageLoad {
    private let request = LoomImageRequestSlot<LoomPixelImage?>()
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
        request.load(start) { [weak self] image, _ in self?.image = image }
    }

    public static var shownImage: LoomPixelImage? { nil }
    public static var rasterSpace: LoomColorSpace? { nil }
}
#endif

import LoomCore
import LoomGlassHosting

public struct LoomPlatformContext {
    public var makeNativeControl: LoomNativeControlFactory?
    public var previewNativeControl: LoomNativeControlPreview?
    public var makeGlass: LoomGlassFactory?
    public var makeGlassGroup: LoomGlassGroupFactory?
    public var textMenu: LoomTextMenuPresenter?

    public init() {}
}

public extension LoomUIContext {
    var previewNativeControl: LoomNativeControlPreview? {
        get { platform.previewNativeControl }
        set { platform.previewNativeControl = newValue }
    }

    var makeGlass: LoomGlassFactory? {
        get { platform.makeGlass }
        set { platform.makeGlass = newValue }
    }

    var makeGlassGroup: LoomGlassGroupFactory? {
        get { platform.makeGlassGroup }
        set { platform.makeGlassGroup = newValue }
    }
}

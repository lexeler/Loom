#if LOOM_PORTABLE
public struct LoomPlatformContext {
    public var makeNativeControl: LoomNativeControlFactory?
    public var textMenu: LoomTextMenuPresenter?

    public init() {}
}
#endif

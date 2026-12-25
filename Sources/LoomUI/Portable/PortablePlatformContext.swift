#if LOOM_PORTABLE
public struct LoomPlatformContext {
    public var makeNativeControl: LoomNativeControlFactory?
    public var textMenu: LoomTextMenuPresenter?

    public init() {}

    static func textSystem(theme: LoomTheme) -> LoomContextTextSystem? { TextSystem(theme: theme, hostTextRegistry: nil) }
}

extension TextSystem: LoomContextTextSystem {}
#endif

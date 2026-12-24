import LoomCore

extension LoomView: LoomThemeReader {
    public var loomThemeKey: Value { .int(theme.identity) }

    #if LOOM_PORTABLE
    public var loomBackingScale: Value { .double(Double(themeScale)) }
    #else
    public var loomBackingScale: Value { .double(Double(renderer.scale)) }
    #endif

    public func loomColorComponents(_ color: Value) -> Value {
        LoomThemeComponents.value(of: color) { ref in theme.colorOrNil(ref).flatMap { LoomTheme.srgbComponents($0) } }
    }

    public func loomObserveTheme(_ changed: @escaping () -> Void) -> () -> Void {
        #if LOOM_PORTABLE
        if themeListeners.isEmpty { observedThemeScale = themeScale }
        #endif
        return themeListeners.add(changed)
    }

    package func notifyThemeListeners() {
        themeListeners.notify()
    }
}

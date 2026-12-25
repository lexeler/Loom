import LoomCore

extension Screen: LoomThemeReader {
    public var loomThemeKey: Value { .int(type.palette.identity) }

    public var loomBackingScale: Value { .double(scale) }

    public func loomColorComponents(_ color: Value) -> Value {
        LoomThemeComponents.value(of: color) { ref in type.palette.ink(ref).map { [$0.r, $0.g, $0.b, $0.a] } }
    }

    public func loomObserveTheme(_ changed: @escaping () -> Void) -> () -> Void { themeListeners.add(changed) }
}

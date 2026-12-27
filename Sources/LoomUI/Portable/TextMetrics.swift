import Foundation
import LoomCore

public enum LoomTextMetrics {
    public typealias HostFonts = LoomTextMeasure.HostFont

    public static func setHostFonts(_ provider: HostFonts?, digits: HostFonts? = nil) {
        LoomTextMeasure.setHostFont(provider, digits: digits)
    }

    public static var fontsRevision: Int { LoomTextMeasure.fontsRevision + LoomTextShapers.revision }

    static func font(_ spec: FontSpec, theme: LoomTheme? = nil) -> LoomFont {
        if let theme, theme.fontFamily != nil, spec.designName != "app" {
            return theme.font(spec)
        }
        guard spec.style == nil, let size = spec.size else { return (theme ?? .light).font(spec) }
        return LoomTextMeasure.font(spec, size: size) { LoomTheme.light.font(spec) }
    }
}

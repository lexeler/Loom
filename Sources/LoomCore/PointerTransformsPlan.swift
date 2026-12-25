import Foundation

public enum LoomPointerTransformsPlan {
    public static let maxColors = 4096

    public static func validColorListCount(_ count: Int) -> Bool {
        count > 0 && count <= maxColors
    }

    public static func targetOpacity(hidesWithoutShift: Bool, shiftVisible: Bool, styleOpacity: Float, currentOpacity: Float) -> Float? {
        guard hidesWithoutShift else { return nil }
        let next: Float = shiftVisible ? styleOpacity : 0
        return next == currentOpacity ? nil : next
    }

    public static func shouldReuseBinding(sameSpecification: Bool, sameReference: @autoclosure () -> Bool) -> Bool {
        sameSpecification && sameReference()
    }

    public static func shouldRestoreBackground(hadColors: Bool) -> Bool {
        hadColors
    }

    public static func shouldReplaceBackgroundColor(hasColor: Bool, hasShader: Bool, colorsEqual: @autoclosure () -> Bool) -> Bool {
        hasColor && !hasShader && !colorsEqual()
    }
}

import Foundation
import LoomCore

enum LoomSurfaceValues {
    static func field(_ v: Value, _ names: String...) -> Value? {
        guard case let .record(r) = v else { return nil }
        for n in names { if let x = r[n] { return x } }
        return nil
    }

    static func number(_ v: Value, _ names: String..., default d: CGFloat) -> CGFloat {
        guard case let .record(r) = v else { return d }
        for n in names { if let x = r[n]?.asCoordinate { return x } }
        return d
    }
}

enum LoomSurfaceStyle {
    enum Sampling: String { case nearest, linear, trilinear }
    enum Blend: Equatable {
        case named(String)
        case filter(String)
    }

    static func dashPattern(_ v: Value) -> [Double]? { LoomStrokeDash(v)?.pattern }

    private static let blendModes: Set<String> = ["multiply", "screen", "overlay", "darken", "lighten", "colorDodge", "colorBurn", "softLight", "hardLight", "difference", "exclusion", "hue", "saturation", "color", "luminosity", "sourceAtop", "sourceIn", "sourceOut", "sourceOver", "linearBurn", "linearDodge", "subtract", "divide"]

    static func samplingFilters(_ name: String) -> (minify: Sampling, magnify: Sampling) {
        switch name {
        case "nearest": return (.nearest, .nearest)
        case "trilinear": return (.trilinear, .linear)
        default: return (.linear, .linear)
        }
    }

    private static let coreAnimationBlends: Set<String> = Set(["plusL", "plusD"] + blendModes.filter { !$0.hasPrefix("source") }.map { $0 + "BlendMode" })

    static func blendFilter(_ name: String) -> Blend? {
        if coreAnimationBlends.contains(name) { return .named(name) }
        guard blendModes.contains(name) else { return nil }
        let base = name.prefix(1).uppercased() + name.dropFirst()
        if name.hasPrefix("source") { return .filter("CI\(base)Compositing") }
        return .filter("CI\(base)BlendMode")
    }
}

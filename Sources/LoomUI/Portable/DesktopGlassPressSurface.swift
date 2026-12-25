#if LOOM_PORTABLE && (os(Linux) || os(Windows))
import LoomCore
import LoomGeometry

@_spi(LoomDesktop) public protocol LoomDesktopGlassPressSurface: AnyObject {
    func canPressGlass(_ element: Element) -> Bool
    func pressGlass(_ element: Element, transform: LoomTransform3D?, timing: LoomCurve?) -> Bool
    func pressedGlassFrame(of element: Element) -> CGRect?
    func cancelExternalGlassPresses()
}

extension LoomGlassPressMotion {
    var desktopTiming: LoomCurve? {
        switch self {
        case .immediate: return nil
        case .liftOn: return Self.liftOnTiming
        case .liftOff: return Self.liftOffTiming
        }
    }

    private static let liftOnTiming = timing(.liftOn)
    private static let liftOffTiming = timing(.liftOff)

    private static func timing(_ parameters: LoomGlassPressSpringParameters) -> LoomCurve {
        let mass = Double(parameters.mass), stiffness = Double(parameters.stiffness), damping = Double(parameters.damping)
        let duration = LoomCurve.settling(mass: mass, stiffness: stiffness, damping: damping)
        return LoomCurve(kind: .spring(mass: mass, stiffness: stiffness, damping: damping), duration: duration, delay: 0)
    }
}
#endif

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

    private static let liftOnTiming = LoomGlassPressSpringParameters.liftOn.curve
    private static let liftOffTiming = LoomGlassPressSpringParameters.liftOff.curve
}
#endif

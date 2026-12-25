#if LOOM_PORTABLE
import LoomGeometry

public final class LoomWindowScale {
    public static let shared = LoomWindowScale()
    public private(set) var percent = LoomWindowScalePlan.defaultPercent
    /// The program that shows the windows. It gets the percent at once and then every new one.
    public var show: ((Int) -> Void)? { didSet { show?(percent) } }

    public func setPercent(_ value: Int) {
        guard value != percent else { return }
        percent = value
        show?(value)
    }
}
#endif

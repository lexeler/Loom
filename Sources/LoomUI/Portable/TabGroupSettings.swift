import Foundation
import LoomCore

public enum LoomTabGroup {
    public static var lensEnabled: () -> Bool = { !LoomView.input.reducesTransparency }
    public static var reduceMotion: () -> Bool = { LoomView.input.reducesMotion }
    public static var now: () -> TimeInterval = { LoomHostClock.now }
    public static var eventTime: () -> TimeInterval = { LoomView.input.eventTime }

    #if LOOM_PORTABLE
    public static func install() {}
    #endif
}

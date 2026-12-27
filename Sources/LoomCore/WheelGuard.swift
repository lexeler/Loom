import Foundation

public enum LoomWheelGuard {
    public static func guards(_ top: Element?, by flag: (Element) -> Bool) -> Bool {
        top?.nearest(where: flag) != nil
    }

    public static func holdsPages(under top: Element?) -> Bool {
        guards(top) { $0.style.blocksPaging }
    }
}

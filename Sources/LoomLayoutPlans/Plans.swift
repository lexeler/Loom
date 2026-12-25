import Foundation
import LoomCore

public enum LoomPlans {
    public static let split = load("SplitLayout")
    public static let navigation = load("NavigationLayout")
    public static let sections = load("SectionsLayout")
    public static let search = load("SearchLayout")
    public static let floating = load("FloatingLayout")
    public static let drawer = load("DrawerLayout")
    public static let modal = load("ModalLayout")
    public static let chrome = load("ChromeLayout")
    public static let morph = load("MorphLayout")

    private static func load(_ name: String) -> Document {
        guard let url = Bundle.module.url(forResource: name, withExtension: "loomb", subdirectory: "Plans"),
              let data = try? Data(contentsOf: url), let document = try? Document(data: data, limits: .bundled) else {
            preconditionFailure("Missing bundled layout plan \(name)")
        }
        return document
    }
}

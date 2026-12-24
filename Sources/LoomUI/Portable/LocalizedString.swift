import Foundation

public var uiLocalizationFunc: ((String) -> String)?

public func localizedString(_ key: String) -> String {
    uiLocalizationFunc?(key) ?? NSLocalizedString(key, comment: "")
}

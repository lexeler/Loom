import Foundation

public enum LoomInterfaceDirection {
    public static let didChange = Notification.Name("LoomNavigationStageDirectionDidChange")

    public static var isRightToLeft = false {
        didSet {
            guard isRightToLeft != oldValue else { return }
            NotificationCenter.default.post(name: didChange, object: nil)
        }
    }
}

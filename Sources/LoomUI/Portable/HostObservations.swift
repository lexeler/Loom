import Foundation

final class LoomHostObservations {
    private var tokens: [Notification.Name: NSObjectProtocol] = [:]

    func watch(_ name: Notification.Name, of object: AnyObject?, _ action: @escaping () -> Void) {
        stop(name)
        tokens[name] = NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { _ in action() }
    }

    func stop(_ name: Notification.Name) {
        if let token = tokens.removeValue(forKey: name) { NotificationCenter.default.removeObserver(token) }
    }

    func stopAll() {
        for token in tokens.values { NotificationCenter.default.removeObserver(token) }
        tokens = [:]
    }

    deinit { stopAll() }
}

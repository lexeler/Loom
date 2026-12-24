import Foundation
import LoomCore
import LoomCoreAnimation

public protocol LoomAppearanceView: AnyObject {
    func applyAppearance(_ theme: AnyObject)
}

public enum LoomAppearance {
    public static var backgroundColor: () -> LoomColor = { .clear }
    public static var listBackgroundColor: () -> LoomColor = { .clear }
    private static var completions: [() -> Void]?

    public static var isChanging: Bool { completions != nil }

    public static func afterChange(_ action: @escaping () -> Void) {
        if isChanging { completions?.append(action) } else { action() }
    }

    public static func change(_ changes: () -> Void) {
        precondition(Thread.isMainThread)
        guard !isChanging else { return changes() }
        LoomFrameCommit.frame(bracket: true) {
            LoomLayerTransaction.begin(animated: false)
            completions = []
            changes()
            while let ready = completions, !ready.isEmpty {
                completions = []
                ready.forEach { $0() }
            }
            completions = nil
            LoomLayerTransaction.commit()
        }
    }
}

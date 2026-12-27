import CLoomBridge

package enum LoomMenuWindowDismissalPolicy {
    package struct Candidate: Equatable {
        package let isSelf: Bool, isVisible: Bool, canBecomeMain: Bool

        package init(isSelf: Bool, isVisible: Bool, canBecomeMain: Bool) {
            (self.isSelf, self.isVisible, self.canBecomeMain) = (isSelf, isVisible, canBecomeMain)
        }

        var window: LoomMenuWindow { .init(same: isSelf, visible: isVisible, main: canBecomeMain) }
        package var isEligible: Bool { loomRustControls ? loom_menu_eligible(window) : !isSelf && isVisible && canBecomeMain }
    }

    package enum MainRestoration: Equatable {
        case previousMain, keyWindow, none
    }

    package static func restoration(
        tookMain: Bool, appActive: Bool, currentMainIsSelf: Bool, currentMainVisible: Bool, previousMain: Candidate?, keyWindow: Candidate?
    ) -> MainRestoration {
        if loomRustControls {
            let main = loom_menu_main(tookMain, appActive, currentMainIsSelf, currentMainVisible, previousMain?.window ?? .init(), keyWindow?.window ?? .init())
            return main == 1 ? .previousMain : main == 2 ? .keyWindow : .none
        }
        guard tookMain, appActive, currentMainIsSelf || !currentMainVisible else { return .none }
        if previousMain?.isEligible == true { return .previousMain }
        if keyWindow?.isEligible == true { return .keyWindow }
        return .none
    }
}

import Foundation

public enum LoomDocumentModalCandidatePolicy {
    public enum PostMorphHold: Equatable {
        case none
        case sourceView
        case region
    }

    public static func shouldSelectRegion(hasSourceView: Bool, regionPlanEnabled: Bool) -> Bool {
        !hasSourceView && regionPlanEnabled
    }

    public static func shouldRestoreLiveContainer(morphStarted: Bool) -> Bool {
        !morphStarted
    }

    public static func shouldDeliverDidAppear(isClosing: Bool) -> Bool {
        !isClosing
    }

    public static func postMorphHold(morphStarted: Bool, hasSourceView: Bool, hasRegionHold: Bool) -> PostMorphHold {
        guard morphStarted else { return .none }
        if hasSourceView { return .sourceView }
        if hasRegionHold { return .region }
        return .none
    }
}

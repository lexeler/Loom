import Foundation
@testable import LoomUI
import XCTest

final class DocumentModalCandidatePolicyTests: XCTestCase {
    func testRegionSelectionRunsOnlyWhenSourceViewIsAbsent() {
        XCTAssertTrue(LoomDocumentModalCandidatePolicy.shouldSelectRegion(hasSourceView: false, regionPlanEnabled: true))
        XCTAssertFalse(LoomDocumentModalCandidatePolicy.shouldSelectRegion(hasSourceView: true, regionPlanEnabled: true))
        XCTAssertFalse(LoomDocumentModalCandidatePolicy.shouldSelectRegion(hasSourceView: false, regionPlanEnabled: false))
    }

    func testMorphContainerAndAppearDecisions() {
        XCTAssertTrue(LoomDocumentModalCandidatePolicy.shouldRestoreLiveContainer(morphStarted: false))
        XCTAssertFalse(LoomDocumentModalCandidatePolicy.shouldRestoreLiveContainer(morphStarted: true))
        XCTAssertTrue(LoomDocumentModalCandidatePolicy.shouldDeliverDidAppear(isClosing: false))
        XCTAssertFalse(LoomDocumentModalCandidatePolicy.shouldDeliverDidAppear(isClosing: true))
    }

    func testPostMorphHoldPrioritizesSourceViewThenRegion() {
        XCTAssertEqual(LoomDocumentModalCandidatePolicy.postMorphHold(morphStarted: false, hasSourceView: true, hasRegionHold: true), .none)
        XCTAssertEqual(LoomDocumentModalCandidatePolicy.postMorphHold(morphStarted: true, hasSourceView: true, hasRegionHold: true), .sourceView)
        XCTAssertEqual(LoomDocumentModalCandidatePolicy.postMorphHold(morphStarted: true, hasSourceView: false, hasRegionHold: true), .region)
        XCTAssertEqual(LoomDocumentModalCandidatePolicy.postMorphHold(morphStarted: true, hasSourceView: false, hasRegionHold: false), .none)
    }
}

#if LOOM_PORTABLE
import LoomCore
import LoomNavigation
@testable import LoomUI
import XCTest

final class PortableViewScaleTests: XCTestCase {
    func testAViewPlaysMirroredScaleTracksAroundItsMiddle() {
        let window = LoomViewWindow(size: CGSize(width: 200, height: 200)), view = LoomHostView(frame: CGRect(x: 20, y: 10, width: 100, height: 80))
        window.root.addSubview(view)
        view.applyKeyframes(LoomKeyframes(values: ["scale": [0.5, 0.5], "scaleY": [0.5, 0.5]], duration: 1, repeatCount: 0, autoreverse: false, delay: 0, timing: .named("linear")),
                            LoomKeyframeMirrorOptions(maximumDuration: 60, maximumRepeats: 1), completion: nil)
        XCTAssertEqual(view.shownFrame, CGRect(x: 45, y: 40, width: 50, height: 20))
        view.removeKeyframes()
        XCTAssertEqual(view.shownFrame, view.frame)
    }
}
#endif

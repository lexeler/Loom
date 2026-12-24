@testable import LoomUI
import XCTest

final class GPUIMirrorClassesTests: XCTestCase {
    private func kind(of ancestors: Set<String>, in classes: GPUIMirrorClasses<String>) -> GPUIMirrorKind {
        classes.kind { ancestors.contains($0) }
    }

    func testEveryNamedClassHasItsKind() {
        let classes = GPUIMirrorClasses<String>(ownMaterials: ["OwnGlass"]) { $0 }
        for name in ["CAMetalLayer", "NSText", "AVPlayerLayer", "AVSampleBufferDisplayLayer", "AVCaptureVideoPreviewLayer",
                     "CAOpenGLLayer", "CALayerHost", "WKWebView", "NSTextInsertionIndicator"] {
            XCTAssertEqual(kind(of: [name], in: classes), .native, name)
        }
        let others: [(String, GPUIMirrorKind)] = [
            ("CABackdropLayer", .backdrop), ("OwnGlass", .material), ("NSVisualEffectView", .material), ("NSGlassEffectView", .material),
            ("CAShapeLayer", .shape), ("CAGradientLayer", .gradient), ("CAReplicatorLayer", .replicator),
            ("CAEmitterLayer", .emitter), ("CATransformLayer", .transform), ("CALayer", .plain), ("NSGlassEffectContainerView", .plain),
        ]
        for (name, expected) in others { XCTAssertEqual(kind(of: [name], in: classes), expected, name) }
    }

    func testTheFirstMatchingRuleWins() {
        let classes = GPUIMirrorClasses<String>(ownMaterials: ["OwnGlass"]) { $0 }
        XCTAssertEqual(kind(of: ["CABackdropLayer", "CAMetalLayer", "OwnGlass", "CAShapeLayer"], in: classes), .backdrop)
        XCTAssertEqual(kind(of: ["CAMetalLayer", "OwnGlass", "CAShapeLayer"], in: classes), .native)
        XCTAssertEqual(kind(of: ["OwnGlass", "CAShapeLayer"], in: classes), .material)
        XCTAssertEqual(kind(of: ["CATransformLayer", "CAGradientLayer"], in: classes), .gradient)
    }

    func testClassesTheSystemDoesNotHaveMatchNothing() {
        let missing: Set = ["CABackdropLayer", "NSGlassEffectView", "NSGlassEffectContainerView", "CAGradientLayer"]
        let classes = GPUIMirrorClasses<String>(ownMaterials: ["OwnGlass"]) { missing.contains($0) ? nil : $0 }
        for name in missing {
            XCTAssertEqual(kind(of: [name], in: classes), .plain, name)
            XCTAssertFalse(classes.isGlassContainer { $0 == name }, name)
        }
        XCTAssertEqual(kind(of: ["OwnGlass"], in: classes), .material)
        XCTAssertEqual(kind(of: ["CAEmitterLayer"], in: classes), .emitter)
    }

    func testOnlyTheGlassContainerIsAContainer() {
        let classes = GPUIMirrorClasses<String>(ownMaterials: []) { $0 }
        XCTAssertTrue(classes.isGlassContainer { $0 == "NSGlassEffectContainerView" })
        XCTAssertFalse(classes.isGlassContainer { $0 == "NSGlassEffectView" })
        XCTAssertFalse(classes.isGlassContainer { _ in false })
    }

    func testAnAddedNativeClassIsNative() {
        var classes = GPUIMirrorClasses<String>(ownMaterials: []) { $0 }
        XCTAssertEqual(kind(of: ["Video", "CAShapeLayer"], in: classes), .shape)
        classes.natives.append("Video")
        XCTAssertEqual(kind(of: ["Video", "CAShapeLayer"], in: classes), .native)
    }
}

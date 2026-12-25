#if LOOM_PORTABLE
import Foundation
import LoomCore
import LoomNavigation

extension LoomDrawerCurvePlan {
    var stageTiming: LoomStageTiming {
        switch self {
        case .linear: return LoomStageTiming(name: .linear)
        case .easeIn: return LoomStageTiming(name: .easeIn)
        case .easeOut: return LoomStageTiming(name: .easeOut)
        case .easeInOut: return LoomStageTiming(name: .easeInEaseOut)
        case let .cubic(x1, y1, x2, y2): return LoomStageTiming(controlPoints: x1, y1, x2, y2)
        }
    }
}

public extension LoomDrawerMotion {
    func move(_ host: LoomHost, to frame: CGRect) {
        guard let view = host.hostView else { return }
        let from = view.shownFrame.origin
        view.frame = frame
        guard duration > 0, from != frame.origin else { return }
        view.slide(from: CGPoint(x: from.x - frame.minX, y: from.y - frame.minY), .named("easeOut", duration), completion: nil)
    }
}

extension LoomDrawer {
    static func passPose(of previous: LoomView, to next: LoomView) {
        if let transform = previous.layer?.affineTransform { next.layer?.setAffineTransform(transform) }
    }

    func play(_ transition: LoomDrawerTransition, completion: (() -> Void)?) {
        guard let panel = content.layer, let scrim = view.layer else { return }
        let curves = motion.plan.curves(entering: transition.entering)
        func moved(_ x: CGFloat) -> LoomRunValue {
            var transform = LoomTransform3D()
            transform.m41 = x
            return .transform(transform)
        }
        func dim(_ alpha: CGFloat) -> LoomColor { .loomSRGB(red: 0, green: 0, blue: 0, alpha: alpha) }
        let shift = transition.entering ? transition.slide.start : panel.placedTransform.tx
        let shade = transition.entering ? dim(transition.scrim.start) : scrim.shownBackground ?? dim(transition.scrim.start)
        panel.setAffineTransform(LoomTransform(translationX: transition.slide.target, y: 0))
        scrim.backgroundColor = dim(transition.scrim.target)
        guard transition.duration > 0 else {
            completion?()
            return
        }
        func run(_ layer: SimpleLayer, _ key: String, _ target: LoomRunTarget, _ values: [LoomRunValue], _ curve: LoomDrawerCurvePlan, completion: (() -> Void)? = nil) {
            var run = LoomLayerRun(key: key, target: target, values: values, begin: LoomHostMotion.now(), duration: transition.duration)
            run.sample = LoomRunCurves.progress(.timed(curve.timing, duration: transition.duration, delay: 0))
            run.completion = completion
            LoomLayerRuns.of(layer).add(run)
        }
        run(scrim, LoomDrawer.scrimKey, .background, [.color(shade), .color(dim(transition.scrim.target))], curves.scrim)
        run(panel, LoomDrawer.slideKey, .transform, [moved(shift), moved(transition.slide.target)], curves.slide, completion: completion)
    }
}
#endif

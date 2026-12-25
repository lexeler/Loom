import Foundation
import LoomCore
import LoomCoreAnimation
import LoomCoreAnimationCA
import LoomNavigation

extension LoomDrawerCurvePlan {
    var stageTiming: LoomStageTiming { timing.function }
}

extension LoomDrawer {
    static func passPose(of previous: LoomView, to next: LoomView) {
        if let transform = previous.layer?.transform { next.layer?.transform = transform }
    }

    func play(_ transition: LoomDrawerTransition, completion: (() -> Void)?) {
        content.wantsLayer = true
        LoomLayerTransaction.begin(animated: false)
        if let completion { LoomLayerTransaction.onCompletion(completion) }
        func change(_ layer: LoomPluginLayer?, _ keyPath: String, key: String, _ track: LoomDrawerTransition.Track, curve: LoomDrawerCurvePlan, value: (CGFloat) -> Any) {
            guard let layer else { return }
            let presented = transition.entering ? nil : layer.presentation()?.value(forKeyPath: keyPath) ?? layer.value(forKeyPath: keyPath)
            let end = value(track.target)
            layer.setValue(end, forKeyPath: keyPath)
            guard transition.duration > 0 else { return }
            layer.add(LoomCurve.timed(curve.timing, duration: transition.duration, delay: 0).animation(keyPath: keyPath, from: presented ?? value(track.start), to: end), forKey: key)
        }
        let curves = motion.plan.curves(entering: transition.entering)
        change(content.layer, "transform.translation.x", key: LoomDrawer.slideKey, transition.slide, curve: curves.slide) { $0 }
        change(view.layer, "backgroundColor", key: LoomDrawer.scrimKey, transition.scrim, curve: curves.scrim) { CGColor(gray: 0, alpha: $0) }
        LoomLayerTransaction.commit()
    }
}

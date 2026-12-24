import Foundation
import LoomCore
import LoomGame

extension LoomScenePlugin {
    func applyGameConfig(_ r: LoomRecord?) {
        game.configureRig(r, smoothing: config.camera.smoothing, seed: config.seed)
        game.budget.configure(r, trust: view?.trust ?? .untrusted)
        if let ph = physics { applyTiming(ph, r) }
    }

    func applyTiming(_ ph: ScenePhysics, _ r: LoomRecord?) {
        ph.applyTiming(r, trust: view?.trust ?? .untrusted, fixedTicking: game.fixedTicking, ticksPerSecond: scene.limits.ticksPerSecond)
        if game.fixedTicking, ph.fixedTick == nil {
            ph.fixedTick = { [weak self, weak ph] in
                guard let self, let ph, let view = self.view else { return }
                guard !self.game.budget.frozen else { return }
                self.needsDraw = false
                let t0 = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                _ = view.handle("fixedTick", [.double(Double(min(ph.tickEvery, ph.clock.hz)) / Double(ph.clock.hz))])
                if self.game.budget.record(Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - t0) / 1e6) {
                    NSLog("Loom3D: %@", self.game.budget.diagnostic)
                    if self.handlers.contains("budget3d") { ph.notes.append(("budget3d", [.string(self.game.budget.diagnostic)])) }
                }
                if self.needsDraw { self.scene.update() }
            }
        }
    }
}

#if os(Linux) || os(Windows)
import CLoomHost
#if os(Linux)
import CoreFoundation
#endif
import Foundation
import Loom2D
import Loom3D
import LoomAudio
import LoomCore
import LoomUI

extension Screen: LoomAudioHost {
    var bounds: CGRect { CGRect(origin: .zero, size: size) }
    var sounds: LoomAudioAssetSource? { hostingView?.sounds ?? options?.sounds }
    var spatialAudioSources: [LoomSpatialAudioSource] {
        let sources: [LoomSpatialAudioSource?] = [physicsSimulation, scenes?.first]
        return sources.compactMap { $0 }
    }
    var audioPlugin: LoomAudioPlugin? { sound }

    var loomIsVisible: Bool {
        guard let parent else { return Desktop.windows.values.contains { $0.screen === self } }
        return parent.loomIsVisible && parent.nested.values.contains { $0 === self }
    }
}

final class HostAudio: LoomAudioDevice {
    private static weak var mixer: LoomAudioMixer?
    private static var block: [Float] = []

    static func install() {
        #if !(os(Windows) && LOOM_PLATFORM_SERVICES)
        loom_host_attend { HostTimers.deliver() }
        #endif
        let timers = HostTimers()
        LoomAudioTimers.shared = timers
        LoomStandardLibrary.hostTime = timers.time
        LoomAudioMixer.makeDevice = { mixer in
            HostAudio.mixer = mixer
            return HostAudio()
        }
        if LoomAudio.soundLoader == nil {
            LoomAudio.soundLoader = { name, finish in
                SoundFiles.reportUnknown(name)
                finish(nil)
            }
        }
        LoomAudio.install()
    }

    var isRendering: Bool { loom_audio_playing() }

    func start() -> Bool {
        loom_audio_start({ frames in
            guard let mixer = HostAudio.mixer else { return }
            if HostAudio.block.count != Int(frames) * 2 { HostAudio.block = [Float](repeating: 0, count: Int(frames) * 2) }
            mixer.render(into: &HostAudio.block)
            loom_audio_queue(HostAudio.block, HostAudio.block.count)
        }, {
            LoomAudioTimers.shared.main { HostAudio.mixer?.deviceLost() }
        })
    }

    func pause() { loom_audio_pause() }
}

final class HostTimers: LoomAudioScheduling {
    static var signal: () -> Void = { loom_host_signal() }
    static var budget = 0.004
    private static let pause = 0.016
    private static let resume = DispatchQueue(label: "loom.timers.resume")

    static func deliver() {
        let end = LoomTraceClock.uptime() + budget
        while handled() {
            guard LoomTraceClock.uptime() < end else {
                resume.asyncAfter(deadline: .now() + pause) { signal() }
                return
            }
        }
    }

    #if os(Linux)
    private static func handled() -> Bool { CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0, true) == .handledSource }
    #else
    private static func handled() -> Bool {
        for _ in 0..<8 { _ = RunLoop.main.run(mode: .default, before: .distantPast) }
        return false
    }
    #endif

    private let queue = DispatchQueue(label: "loom.timers")

    var time: LoomHostTime {
        LoomHostTime(now: LoomTraceClock.uptime, date: { Date().timeIntervalSince1970 }, wait: { self.schedule(after: $0, $1) })
    }

    func schedule(after seconds: Double, _ work: @escaping () -> Void) -> () -> Void { start(seconds, repeating: .infinity, work) }
    func schedule(every seconds: Double, _ work: @escaping () -> Void) -> () -> Void { start(seconds, repeating: seconds, work) }

    func main(_ work: @escaping () -> Void) {
        DispatchQueue.main.async(execute: work)
        Self.signal()
    }

    private func start(_ delay: Double, repeating interval: Double, _ work: @escaping () -> Void) -> () -> Void {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        var cancelled = false
        timer.schedule(deadline: .now() + delay, repeating: interval)
        timer.setEventHandler { [weak self] in
            self?.main { if !cancelled { work() } }
        }
        timer.resume()
        return {
            cancelled = true
            timer.cancel()
        }
    }
}
#endif

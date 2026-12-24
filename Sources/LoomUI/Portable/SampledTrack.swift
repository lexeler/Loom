import Foundation
import LoomCore

final class LoomSampledKeyframeTrack<Layer: LoomSampledLayer> {
    struct Channel {
        let name: String
        let track: LoomKeyframeTrack
        var shown: Double?
    }

    final class Group {
        let head: LoomSampledLayer
        let copies: [LoomSampledLayer]
        let frames: [Any]
        var offsets: [Channel]
        var fades: [Channel]

        init(head: LoomSampledLayer, copies: [LoomSampledLayer], frames: [Any], offsets: [Channel], fades: [Channel]) {
            self.head = head
            self.copies = copies
            self.frames = frames
            self.offsets = offsets
            self.fades = fades
        }

        func remove() {
            head.removeFromSuperlayer()
            copies.forEach { $0.removeFromSuperlayer() }
        }
    }

    weak var layer: Layer?
    weak var clock: Element?
    var group: Group?
    let time: LoomKeyframeClock
    var channels: [Channel]
    let frameKeys: [Double]
    let frames: [Any]
    var shownFrame = -2
    private(set) var finished = false

    init(layer: Layer, start: Double, keyframes k: LoomKeyframes, channels: [Channel], frameKeys: [Double], frames: [Any]) {
        self.layer = layer
        time = LoomKeyframeClock(k, start: start)
        self.channels = channels
        self.frameKeys = frameKeys
        self.frames = frames
    }

    var writesText: Bool { !frames.isEmpty }
    var writesOpacity: Bool { channels.contains { $0.name == "opacity" } }
    var writesTransform: Bool { channels.contains { $0.name != "opacity" } }

    func frameIndex(at u: Double) -> Int {
        LoomKeyframes.step(at: u, of: frames.count, in: frameKeys)
    }

    func apply(at now: Double, timeline: (LoomKeyframeTimeline, Double)?, force: Bool) {
        guard let layer else { return }
        let warp = timeline.flatMap { LoomKeyframeWarp($0.0, since: $0.1, duration: time.duration, at: now) }
        guard let u = timeline == nil ? time.progress(at: now) : warp?.progress else {
            finished = true
            return
        }
        LoomLayerTransaction.begin(animated: false)
        func sample(_ c: Channel) -> Double { warp.map { c.track.value(at: $0) } ?? c.track.value(at: u) }
        for index in channels.indices {
            let v = sample(channels[index])
            guard force || channels[index].shown != v else { continue }
            channels[index].shown = v
            if channels[index].name == "opacity" {
                if let group { group.head.opacity = Float(v) } else { layer.opacity = Float(v) }
            } else {
                layer.setTranslation(v, vertical: channels[index].name == "y")
            }
        }
        if let group {
            if layer.opacity != 1 { layer.opacity = 1 }
            for index in group.copies.indices {
                let y = sample(group.offsets[index])
                if force || group.offsets[index].shown != y {
                    group.offsets[index].shown = y
                    group.copies[index].setTranslation(y, vertical: true)
                }
                let alpha = sample(group.fades[index])
                if force || group.fades[index].shown != alpha {
                    group.fades[index].shown = alpha
                    group.copies[index].opacity = Float(alpha)
                }
            }
        }
        if !frames.isEmpty {
            let index = frameIndex(at: u)
            if force || index != shownFrame {
                shownFrame = index
                let frame = frames[index]
                if let group {
                    group.head.contents = frame is NSNull ? nil : frame
                    let copy = group.frames[index]
                    for layer in group.copies { layer.contents = copy is NSNull ? nil : copy }
                } else {
                    layer.contents = frame is NSNull ? nil : frame
                }
            }
        }
        LoomLayerTransaction.commit()
    }
}

import LoomCore

extension LoomSampledKeyframeTrack {
    static func splitChannels(_ keyframes: LoomKeyframes, mirrored: Bool) -> (channels: [Channel], rest: LoomKeyframes) {
        var channels: [Channel] = []
        var rest = keyframes
        rest.sampled = false
        for name in ["opacity", "x", "y"] {
            guard let values = keyframes.values[name] else { continue }
            let sign: Double = name == "x" && mirrored ? -1 : 1
            channels.append(Channel(name: name, track: LoomKeyframeTrack(values.map { $0 * sign }, in: keyframes, named: name)))
            rest.values[name] = nil
        }
        return (channels, rest)
    }

    static func copyChannels(_ copies: LoomKeyframeCopies, alongside y: LoomKeyframeTrack) -> (offsets: [Channel], fades: [Channel])? {
        guard let tracks = copies.tracks(alongside: y) else { return nil }
        return (tracks.map { Channel(name: "copy", track: $0.offset) }, tracks.map { Channel(name: "copy", track: $0.fade) })
    }
}

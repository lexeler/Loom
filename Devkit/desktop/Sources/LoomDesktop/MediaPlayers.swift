import CLoomHost
import LoomCore

final class MediaPlayers {
    struct Player {
        weak var element: Element?
        let revision: Int?
        var clock = LoomMediaClock()
        var copy: PictureCopy?
    }

    private var sources: [String: LoomMediaSource?] = [:]
    private var timelines: [UInt32: (revision: Int?, value: LoomMediaTimeline)] = [:]
    private(set) var players: [ObjectIdentifier: Player] = [:]
    private static let loop = LoomMediaSource("media:loop")
    var inActiveWindow = true
    private var events: [(element: Element, event: Value)] = []

    func source(_ name: String) -> LoomMediaSource? {
        if let known = sources[name] { return known }
        let made = LoomMediaSource(name)
        if sources.count > 512 { sources.removeAll() }
        sources[name] = .some(made)
        return made
    }

    private func timeline(_ id: UInt32, revision: Int?) -> LoomMediaTimeline {
        if let known = timelines[id], known.revision == revision { return known.value }
        let made = LoomMediaTimeline(starts: (0..<loom_image_frame_count(id)).map { loom_image_frame_start(id, $0) }, duration: loom_image_duration(id))
        timelines[id] = (revision, made)
        return made
    }

    func show(_ e: Element, _ name: String, _ id: UInt32, revision: Int? = nil, isGone: Bool = false, at now: Double) -> (id: UInt32, time: Double, moves: Bool)? {
        guard loom_image_state(id) == 1 else { return nil }
        let own = source(name).flatMap { $0.controlsPlayback ? $0 : nil }
        guard let source = own ?? (loom_image_frame_count(id) > 1 ? Self.loop : nil) else { return nil }
        let key = ObjectIdentifier(e), timeline = timeline(id, revision: revision)
        var player = players.removeValue(forKey: key).flatMap { $0.element === e && $0.revision == revision ? $0 : nil } ?? Player(element: e, revision: revision)
        let shown = player.clock.show(source, timeline, at: now, inActiveWindow: inActiveWindow)
        var time = timeline.time(showing: shown.frame), moves = shown.moves
        if timeline.isAnimated { PictureCopy.show(shown.phase, of: id, revision: revision, in: &player.copy) } else { player.copy = nil }
        if let copy = player.copy {
            if copy.phase == shown.phase { (copy.time, copy.moves) = (time, moves) } else { (time, moves) = (copy.time, copy.moves) }
        }
        players[key] = player
        if own != nil, !isGone, e.style.onChange != nil { events += shown.events.map { (e, $0) } }
        return (player.copy?.id ?? id, time, moves)
    }

    func settle() {
        guard players.values.contains(where: { $0.element == nil }) else { return }
        players = players.filter { $0.value.element != nil }
    }

    func takeEvents() -> [(element: Element, event: Value)] {
        guard !events.isEmpty else { return [] }
        defer { events = [] }
        return events
    }
}

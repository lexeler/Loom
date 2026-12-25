import Foundation
import LoomCore

final class LinearBar {
    struct Shown {
        let container: CGRect
        let fetching: CGRect
        let ranges: [CGRect]
        let preview: CGRect?
        let progress: CGRect
        let scrubber: CGRect?
        let wait: Double?
    }

    private var run = LoomLinearPlayback()
    private var stamp: UInt32?
    private(set) var geometry = LoomLinearGeometry()
    private var playback: LoomLinearOptions.Playback?
    private(set) var shown: Shown?

    private static func value(_ s: ElementStyle) -> CGFloat {
        let span = s.maxValue - s.minValue
        return CGFloat(span > 0 ? max(0, min(1, (s.value - s.minValue) / span)) : 0)
    }

    func show(_ e: Element, scrubbed: Double?, in bounds: CGRect, scale: CGFloat, visible: Bool, at time: Double, size: (String) -> CGSize?) -> Shown {
        if stamp != e.styleStamp {
            stamp = e.styleStamp
            geometry = SeekBar.geometry(e)
            playback = LoomLinearOptions.playback(e.style.playback)
        }
        let c = geometry.container(in: bounds, scale: scale), value = scrubbed.map { CGFloat($0) } ?? Self.value(e.style)
        var progress = geometry.progress(at: value, in: c, scale: scale), wait: Double?, played: CGFloat?
        if let playback, scrubbed == nil {
            _ = run.apply(playback, at: time, width: 0, scrubber: .zero, attached: run.isRunning(at: time))
            let fraction = CGFloat(run.fraction(at: time))
            played = fraction
            progress.size.width = LoomLinearGeometry.floor(c.width * fraction, scale)
            if visible { wait = run.wait(at: time, steps: Double(c.width * scale)) }
        } else {
            run = LoomLinearPlayback()
        }
        let preview = geometry.preview(at: value, in: c, scale: scale)
        let knob = geometry.options.scrubber.isEmpty ? nil : size(geometry.options.scrubber).map { size in
            var frame = geometry.scrubber(size: size, progressWidth: progress.width, in: c, bounds: bounds, scale: scale)
            if let played { frame.origin.x = c.minX + c.width * played - size.width / 2 }
            return frame
        }
        let made = Shown(container: c, fetching: geometry.fetching(in: c, scale: scale), ranges: geometry.visibleRanges(at: value).map { geometry.frame(of: $0, in: c, scale: scale) },
                         preview: preview.flatMap { $0.hidden ? nil : $0.frame }, progress: progress, scrubber: knob, wait: wait)
        shown = made
        return made
    }
}

extension Painter {
    func linear(_ e: Element, _ look: Look, _ c: Canvas, _ bounds: CGRect, _ visible: Area) {
        let bar = look.linear ?? LinearBar(), s = e.style
        look.linear = bar
        let shown = bar.show(e, scrubbed: scrub.flatMap { $0.element === e ? $0.fraction : nil }, in: bounds, scale: scale,
                             visible: !c.t.area(bounds).shared(visible).isEmpty, at: media, size: images.size)
        let options = bar.geometry.options, track = shown.container, radius = bar.geometry.radius
        let loaded = palette.ink(ColorRef(options.fetchingColor), "disabledTrack"), corners = Radii(Double(radius)).clamped(track.size)
        c.clipping(track, corners) { inner in
            func fill(_ rect: CGRect, _ radius: CGFloat, _ ink: Ink?) {
                inner.fill(rect.offsetBy(dx: track.minX, dy: track.minY), Radii(Double(radius)).clamped(rect.size), ink)
            }
            inner.fill(track, corners, palette.ink(s.background))
            fill(shown.fetching, radius, loaded)
            for range in shown.ranges { fill(range, radius, loaded) }
            if let preview = shown.preview { fill(preview, 0, palette.ink(ColorRef(options.previewColor))) }
            fill(shown.progress, bar.geometry.progressRadius, palette.ink(s.tint, "accent"))
        }
        if let rect = shown.scrubber { draw(options.scrubber, c, rect, Radii(), mode: "stretch", current: palette.ink(e.effectiveForeground, "text"), tint: nil) }
        if let wait = shown.wait { again(wait) }
    }
}

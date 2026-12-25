import Foundation
import LoomCore

enum Flattener {
    static func hasFlatKinds(_ e: Element) -> Bool {
        let known = e.flatKinds
        if known != 0 { return known == 1 }
        let flat = holdsFlatKinds(e)
        e.flatKinds = flat ? 1 : 2
        return flat
    }

    private static func holdsFlatKinds(_ e: Element) -> Bool {
        switch e.kind {
        case .forEach where e.style.onMove != nil: return false
        case .glassWave: return false
        case .toggle, .slider, .stepSlider, .segments, .media, .textField, .spinner, .scroll, .hscroll, .list, .hlist, .progress, .radialProgress, .infiniteProgress, .voiceBlob, .pieChart, .searchField, .tokenField, .fireTimer, .timePicker, .colorPicker, .codeField, .keyEntry, .chart, .chartPreview, .chartLegend: return false
        default: break
        }
        let children = e.children
        var i = 0
        while i < children.count {
            if !hasFlatKinds(children[i]) { return false }
            i += 1
        }
        return true
    }

    static func isTextBox(_ e: Element) -> Bool {
        let s = e.style
        guard !e.children.isEmpty, s.background != nil, case .record = s.corners, e.kind != .text, e.kind != .circle, e.kind != .image, e.kind != .svg, !e.kind.isTransparent else { return false }
        return s.opacity == 1 && s.borderWidth == 0 && s.borderSides == .null && s.pathData.isEmpty && onlyText(e)
    }

    enum TextCellKind { case none, bare, solid }

    static func textCellKind(_ e: Element, margin: CGSize, paints: (ColorRef) -> Bool) -> TextCellKind {
        guard isSimpleTextContainer(e, margin: margin) else { return .none }
        let s = e.style
        guard let bg = s.background else { return .bare }
        if bg == .token("clear") { return .bare }
        if !paints(bg) { return .bare }
        return s.corners == .null ? .solid : .none
    }

    static func isBareText(_ e: Element, margin: CGSize, paints: (ColorRef) -> Bool) -> Bool {
        guard isSimpleTextContainer(e, margin: margin) else { return false }
        return !(e.style.background.map(paints) ?? false)
    }

    static func isSolidText(_ e: Element, margin: CGSize, paints: (ColorRef) -> Bool) -> Bool {
        let s = e.style
        guard s.corners == .null, let bg = s.background, isSimpleTextContainer(e, margin: margin) else { return false }
        return paints(bg)
    }

    private static func isSimpleTextContainer(_ e: Element, margin: CGSize) -> Bool {
        guard e.kind == .zstack || e.kind == .hstack || e.kind == .vstack, !e.children.isEmpty, entersAsBareText(e) else { return false }
        let s = e.style
        guard s.opacity == 1, !s.clip, s.borderWidth == 0, s.borderSides == .null, s.pathData.isEmpty,
              s.matchedGeometry.isEmpty, s.pressColor == nil else { return false }
        let room = CGRect(x: margin.width, y: margin.height, width: e.frame.size.width - margin.width * 2, height: e.frame.size.height - margin.height * 2)
        guard room.width >= 0, room.height >= 0 else { return false }
        if e.children.count == 1 {
            let child = e.children[0]
            if child.kind == .text {
                return child.style.opacity == 1 && room.contains(child.frame)
            }
        }
        return onlyText(e) && holdsText(e, in: room)
    }

    static func entersAsBareText(_ e: Element) -> Bool {
        let transition = e.style.transition
        return !transition.isEmpty && bareTransitions.contains(transition) && e.isLazyGridCell
    }

    private static let bareTransitions: Set<String> = ["pop", "scale", "fade", "opacity"]

    private static func holdsText(_ e: Element, in room: CGRect) -> Bool {
        for c in e.children {
            if c.kind == .text {
                if !room.contains(c.frame) { return false }
            } else if !holdsText(c, in: room) {
                return false
            }
        }
        return true
    }

    private static func onlyText(_ e: Element) -> Bool {
        for c in e.children {
            if c.style.opacity != 1 { return false }
            if c.kind == .text { continue }
            guard c.kind.isTransparent, onlyText(c) else { return false }
        }
        return true
    }

    static func needsOwnLayer(_ s: ElementStyle, isDrawnShape: Bool, entersAlone: Bool = false) -> Bool {
        guard s.needsLayer else { return false }
        if isDrawnShape ? s.hasNonShapeEffects : s.hasEffects { return true }
        if s.animation > 0 || s.glassGroup >= 0 || (!entersAlone && !s.transition.isEmpty && s.transition != "none") || s.shadow > 0 || s.pressScale != 1 || s.hoverColor != nil || s.ripple != nil { return true }
        return s.scale != 1 || s.scaleX != 1 || s.scaleY != 1 || s.colorCurve != nil || !s.contentTransition.isEmpty || s.rotation != 0 || s.offsetX != 0 || s.offsetY != 0 || s.zIndex != 0 || s.keyframes != nil || s.flightTargetId != nil || s.rowPin != .null || s.scrollPath != .null
    }

    static func blendsAsGroup(_ child: Element) -> Bool {
        let s = child.style
        if !child.children.isEmpty && (s.opacity != 1 || s.clip) { return true }
        return child.kind == .image && s.opacity != 1 && (s.background != nil || s.borderWidth > 0)
    }
}

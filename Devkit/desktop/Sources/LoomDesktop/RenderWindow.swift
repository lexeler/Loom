import CLoomHost
import Foundation
import LoomCore

struct RenderedField {
    var session: UInt32
    var text = ""
    var isSecret = false
    var anchor: UInt32 = 0
    var caret: UInt32 = 0
    var marked: Range<UInt32>?
    var frame = CGRect.zero
}

protocol LoomRenderWindow: AnyObject {
    var id: UInt32 { get }
    var screen: Screen? { get }
    var shown: [Screen] { get }
    var stage: DesktopStage? { get }
    var isActive: Bool { get }
    var isOccluded: Bool { get }
    var isFullScreen: Bool? { get }
    var pointer: PointerCapture { get }
    var frameScreen: LoomFrameScreen? { get }

    func perform<T>(_ work: () throws -> T) rethrows -> T
    func retitle(_ title: String)
    func redraw()
    func wake(after seconds: Double)
    func pace(_ seconds: Double)
    func shield(_ isShielded: Bool)
    func show(cursor: UInt32)
    func hold(cursor: UInt32?)
    func publish(_ field: RenderedField)
    func offerSelection(_ text: String)
    func pasteSelection()
    func copy(_ text: String)
    func paste()
    func open(link: String)
    func dragFiles(_ paths: [String], from screen: Screen, picture: () -> (FlightPicture, CGRect)?) -> Bool
}

extension LoomRenderWindow {
    var isActive: Bool { loom_host_active() }
    var isOccluded: Bool { loom_window_hidden(id) }
    var isFullScreen: Bool? { nil }
    var pointer: PointerCapture { .system }
    var frameScreen: LoomFrameScreen? { nil }

    func redraw() { CLoomHost.loom_host_redraw() }
    func wake(after seconds: Double) { loom_host_wake(seconds) }
    func pace(_ seconds: Double) { loom_host_pace(seconds) }
    func shield(_ isShielded: Bool) { loom_host_shield(isShielded) }
    func show(cursor: UInt32) { loom_cursor(cursor) }
    func hold(cursor: UInt32?) { if let cursor { loom_cursor_hold(cursor) } else { loom_cursor_release() } }
    func offerSelection(_ text: String) { loom_host_select(text) }
    func pasteSelection() { loom_host_paste_selection() }
    func copy(_ text: String) { loom_host_copy(text) }
    func paste() { loom_host_paste() }
    func open(link: String) { loom_host_open_url(link) }

    func publish(_ field: RenderedField) {
        loom_host_field(field.session, field.text, field.isSecret, field.anchor, field.caret, field.marked?.lowerBound ?? .max, field.marked?.upperBound ?? .max,
                        Float(field.frame.minX), Float(field.frame.minY), Float(field.frame.width), Float(field.frame.height))
    }
}

enum RenderWindows {
    private final class Unopened: LoomRenderWindow {
        let id: UInt32 = 0
        var screen: Screen? { nil }
        var shown: [Screen] { [] }
        var stage: DesktopStage? { nil }

        func perform<T>(_ work: () throws -> T) rethrows -> T { try work() }
        func retitle(_ title: String) {}
        func dragFiles(_ paths: [String], from screen: Screen, picture: () -> (FlightPicture, CGRect)?) -> Bool { false }
    }

    static var all: [LoomRenderWindow] = []
    static var current: LoomRenderWindow = Unopened()
    static var drawsFrames = false
    static var ahead = 0.0

    static func holding(_ screen: Screen) -> LoomRenderWindow { all.first { $0.shown.contains { $0 === screen } } ?? current }
}

func loom_host_redraw() { RenderWindows.current.redraw() }

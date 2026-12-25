import CLoomHost
import Foundation
import LoomCore
import LoomRenderer

struct WindowPlace: Codable, Equatable {
    enum State: String, Codable, CaseIterable { case normal, maximized, fullScreen }

    var frame: CGRect
    var state = State.normal

    init(frame: CGRect, state: State = .normal) { (self.frame, self.state) = (frame, state) }

    init(_ place: LoomWindowPlace) {
        frame = CGRect(x: Double(place.x), y: Double(place.y), width: Double(place.width), height: Double(place.height))
        state = State.allCases.indices.contains(Int(place.state)) ? State.allCases[Int(place.state)] : .normal
    }

    var hosted: LoomWindowPlace {
        LoomWindowPlace(state: UInt32(State.allCases.firstIndex(of: state) ?? 0), x: Float(frame.minX), y: Float(frame.minY),
                  width: Float(frame.width), height: Float(frame.height))
    }

    init?(contentsOf file: URL) {
        guard let data = try? Data(contentsOf: file), let place = try? JSONDecoder().decode(Self.self, from: data) else { return nil }
        self = place
    }

    func write(to file: URL) throws { try JSONEncoder().encode(self).write(to: file, options: .atomic) }
}

extension HostWindow {
    func start(at place: WindowPlace?, minimumSize: CGSize?) {
        if let place { loom_host_place_window(id, place.hosted) }
        if let minimumSize { loom_host_limit_window(id, Float(minimumSize.width), Float(minimumSize.height)) }
    }

    func coverTitleBar(buttons: CGPoint) {
        loom_host_cover_title_bar(id, Float(buttons.x), Float(buttons.y))
        movesByBackground = true
    }

    func setFullScreen(_ wanted: Bool? = nil) {
        perform {
            guard loom_host_select_window(id) == id else { return Log.warn("window \(id) is not open yet") }
            Desktop.turnFullScreen(wanted)
        }
    }

    func stands(at corner: CGPoint) {
        #if LOOM_PORTABLE
        stage?.window.origin = corner
        #endif
    }

    func moved(to place: WindowPlace) {
        guard place != self.place else { return }
        self.place = place
        #if LOOM_PORTABLE
        stage?.moved(fullScreen: place.state == .fullScreen)
        #endif
        placeChanged?(place)
    }
}

extension Desktop {
    static var turnFullScreen: (Bool?) -> Void = { loom_host_full_screen($0.map { $0 ? 1 : 0 } ?? 2) }

    static func fullScreen(_ args: [Value], from document: Screen) -> Bool {
        guard document.runtime.trust >= .app else { return false }
        guard let wanted = args.first else {
            window.setFullScreen()
            return true
        }
        guard case let .bool(wanted) = wanted else { return false }
        window.setFullScreen(wanted)
        return true
    }
}

import CLoomHost
import Foundation
import LoomCore
import LoomRenderer

enum FileDrag {
    static var add: (String) -> Bool = { loom_host_drag_file($0) }
    static var show: (FlightPicture, CGRect) -> Void = { picture, frame in
        _ = loom_host_drag_picture(picture.id, Float(frame.minX), Float(frame.minY), Float(frame.width), Float(frame.height))
    }

    static func paths(_ arguments: [Value]) -> [String] {
        arguments.flatMap { value in value.asList?.compactMap(\.asString) ?? [value.asString].compactMap { $0 } }
    }
}

extension Desktop {
    @discardableResult
    static func dragFiles(_ paths: [String]) -> Bool {
        var starts = false
        for path in paths where !path.isEmpty && FileManager.default.fileExists(atPath: path) { starts = FileDrag.add(path) || starts }
        return starts
    }

    static func dragFiles(_ paths: [String], from document: Screen, picture: () -> (FlightPicture, CGRect)? = { nil }) -> Bool {
        guard dragFiles(paths) else { return false }
        document.releaseCursor()
        if let (picture, frame) = picture() {
            FileDrag.show(picture, document.placement.bounds(frame))
        } else if let (picture, frame) = document.dragPicture() {
            FileDrag.show(picture, frame)
        }
        return true
    }
}

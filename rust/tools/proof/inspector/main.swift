import CoreGraphics
import Foundation

// The Swift side of the proof. It is the real `DevInspectorServer` and `DevInspectorRequest`
// of Sources/LoomTools/Inspector, with a handler that answers as the Telegram app does
// (Telegram-Mac/packages-integration/hooks/DevInspectorInstall.swift) for a window that holds
// one screen and no elements, no modals and no focus. The checks of the arguments are the
// ones of that file, in the same order.

var arguments = Array(CommandLine.arguments.dropFirst())
func option(_ name: String) -> String {
    guard let i = arguments.firstIndex(of: name), i + 1 < arguments.count else { fatalError("missing \(name)") }
    return arguments[i + 1]
}
let socketPath = option("--socket")
let info = URL(fileURLWithPath: option("--info"))
let token = option("--token")
let input = option("--input") == "1"
let title = option("--title")
let width = Double(option("--width"))!
let height = Double(option("--height"))!

func frame(_ w: Double, _ h: Double) -> [Double] { DevInspectorTree.frameArray(CGRect(x: 0, y: 0, width: w, height: h)) }

func window() -> [String: Any] {
    ["id": 1, "title": title, "class": "LoomScreen", "frame": frame(width, height), "content": frame(width, height), "key": true, "main": true, "scale": 1.0]
}

func target(_ request: DevInspectorRequest) throws {
    if let id = request.int("window"), id != 1 { throw DevInspectorError.notFound("Window \(id)") }
}

func point(_ request: DevInspectorRequest) throws -> CGPoint {
    if let id = request.string("id") { throw DevInspectorError.notFound("Element \(id)") }
    if let axid = request.string("axid") { throw DevInspectorError.notFound("View \(axid)") }
    if let given = request.point("point") { return given }
    throw DevInspectorError.badArgument("id, axid or point")
}

func keyIsValid(_ name: String) throws {
    let parts = name.split(separator: "+").map(String.init)
    guard let key = parts.last, !key.isEmpty else { throw DevInspectorError.badArgument("key") }
    let named: Set<String> = ["tab", "space", "return", "enter", "escape", "esc", "delete", "backspace", "forwarddelete", "left", "right", "down", "up", "home", "end", "pageup", "pagedown"]
    if named.contains(key.lowercased()) { return }
    guard key.count == 1 else { throw DevInspectorError.badArgument("key") }
}

func perform(_ request: DevInspectorRequest) throws -> [String: Any] {
    switch request.command {
    case .ping:
        return ["pid": Int(getpid()), "input": input]
    case .windows:
        return ["windows": [window()]]
    case .screens:
        return [
            "navigation": ["depth": 1, "top": "LoomScreen"],
            "loom": [["screen": title, "skin": ["status": "inactive"], "window": 1, "frame": frame(width, height)]],
            "modals": [] as [Any],
            "hiddenChatOnScreen": false,
        ]
    case .back:
        try target(request)
        return [:]
    case .close:
        try target(request)
        throw DevInspectorError.notFound("A modal")
    case .wait:
        guard request.string("id") != nil || request.string("text") != nil else { throw DevInspectorError.badArgument("id or text") }
        try target(request)
        throw DevInspectorError("timeout", "Nothing matched before the timeout.")
    case .click:
        try target(request)
        _ = try point(request)
        return [:]
    case .key:
        try target(request)
        guard let name = request.string("key") else { throw DevInspectorError.badArgument("key") }
        try keyIsValid(name)
        return [:]
    case .type:
        try target(request)
        guard request.string("text") != nil else { throw DevInspectorError.badArgument("text") }
        return [:]
    case .scroll:
        try target(request)
        _ = try point(request)
        return [:]
    case .fling:
        try target(request)
        if request.string("id") != nil || request.string("axid") != nil || request.point("point") != nil { _ = try point(request) }
        let direction = request.string("direction") ?? "up"
        guard direction == "up" || direction == "down" else { throw DevInspectorError.badArgument("direction") }
        return [:]
    case .open:
        guard request.string("route") != nil else { throw DevInspectorError.badArgument("route") }
        throw DevInspectorError.notFound("Screen \(request.string("route")!)")
    case .step:
        throw DevInspectorError("disabled", "Enable local recording on an unlocked screen")
    default:
        throw DevInspectorError("unsupported", "\"\(request.command.rawValue)\" is not served by the Rust inspector yet.")
    }
}

let server = DevInspectorServer(socketPath: socketPath, infoURL: info, token: token) { request, reply in
    do {
        reply(DevInspectorResponse.ok(try perform(request)))
    } catch let error as DevInspectorError {
        reply(DevInspectorResponse.failure(error))
    } catch {
        reply(DevInspectorResponse.failure(DevInspectorError("failed", "\(error)")))
    }
}
server.inputAllowed = { input }
do {
    try server.start()
} catch {
    FileHandle.standardError.write(Data("start failed: \(error)\n".utf8))
    exit(1)
}
print("ready")
fflush(stdout)
dispatchMain()

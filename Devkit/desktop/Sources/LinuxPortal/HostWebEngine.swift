import CLoomHost
import Foundation

final class HostWebEngine {
    static let shared = HostWebEngine()

    private var pages: [UInt32: HostWebPage] = [:]
    private var lastPage: UInt32 = 0
    private(set) var isRunning = false
    var latest: HostWebPage? { pages[lastPage] }

    func start(_ helper: String) -> Bool {
        guard !isRunning else { return true }
        isRunning = loom_webkit_start(helper) { kind, page, text in
            let text = String(cString: text)
            HostMainQueue.async { HostWebEngine.shared.receive(kind, page, text) }
        }
        return isRunning
    }

    func open(_ page: HostWebPage, _ options: [String: Any]) -> UInt32 {
        lastPage += 1
        pages[lastPage] = page
        loom_webkit_open(lastPage)
        send("open", page: lastPage, options)
        return lastPage
    }

    func close(_ page: UInt32) {
        guard pages.removeValue(forKey: page) != nil else { return }
        send("close", page: page)
        loom_webkit_close(page)
    }

    @discardableResult
    func send(_ action: String, page: UInt32 = 0, _ values: [String: Any] = [:]) -> Bool {
        var command = values
        command["do"] = action
        command["page"] = Int(page)
        guard isRunning, JSONSerialization.isValidJSONObject(command), let data = try? JSONSerialization.data(withJSONObject: command) else { return false }
        return loom_webkit_send(String(decoding: data, as: UTF8.self))
    }

    func type(_ page: UInt32, flags: UInt32, name: String, text: String) { pages[page]?.key(name, text: text, flags: flags) }

    private func receive(_ kind: UInt32, _ page: UInt32, _ text: String) {
        switch kind {
        case 0:
            guard let event = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any], let name = event["event"] as? String, let page = event["page"] as? Int else { return }
            pages[UInt32(clamping: page)]?.receive(name, event)
        case 1:
            pages[page]?.draw()
        default:
            isRunning = false
            let ended = pages.values
            pages = [:]
            for page in ended { page.end() }
        }
    }
}

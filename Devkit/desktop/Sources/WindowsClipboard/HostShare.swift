#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import HostInput
import PlatformServices
import PlatformWindows

struct SharedContent {
    var link = ""
    var text: [String] = []
    var files: [String] = []

    init(_ items: [DesktopSharePayloadItem]) {
        for item in items {
            switch item {
            case let .text(string): text.append(string)
            case let .uri(url) where link.isEmpty && url.scheme?.lowercased().hasPrefix("http") == true: link = url.absoluteString
            case let .uri(url): text.append(url.absoluteString)
            case let .file(url): WindowsFormat.path(url).map { files.append($0) }
            }
        }
    }

    var title: String {
        let lines = text.flatMap { $0.split(whereSeparator: \.isNewline) }
        let name = files.first?.split(separator: "\\").last ?? lines.first { !$0.allSatisfy(\.isWhitespace) }
        return name.map(String.init) ?? link
    }
}

final class HostShare: DesktopShareTransport {
    private static let replies = HostReplies<Bool>()

    func showShareUI(_ request: DesktopShareRequest, for window: AnyObject, completion: @escaping (Bool) -> Void) {
        let content = SharedContent(request.items)
        let id = Self.replies.add(completion)
        let shown = !content.title.isEmpty && loom_share_show(id, (window as? WindowsParentWindow)?.windowHandle ?? 0, content.title,
                                                              content.text.joined(separator: "\n"), content.link,
                                                              content.files.joined(separator: "\n")) { id, shared in
            WindowsPlatform.onMain { HostShare.replies.answer(id, shared) }
        }
        if !shown { Self.replies.answer(id, false) }
    }
}
#endif

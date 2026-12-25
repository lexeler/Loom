#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import Foundation
import PlatformWindows

public final class HostTextReader: WindowsTextHost {
    private static let lock = NSRecursiveLock()
    private static var installed: [String] = []
    private static var lastID: UInt32 = 0
    private static var pages: [UInt32: [[WindowsTextWord]]] = [:]

    public init() {}

    public var languages: [String] {
        Self.lock.withLock {
            Self.installed = []
            loom_text_languages { language in HostTextReader.installed.append(String(cString: language)) }
            return Self.installed
        }
    }

    public var maximumSide: Int { Int(loom_text_side()) }

    public func read(_ picture: WindowsTextPicture, language: String) -> WindowsTextPage? {
        guard let width = UInt32(exactly: picture.width), let height = UInt32(exactly: picture.height), !picture.gray.isEmpty else { return nil }
        let id = Self.lock.withLock { () -> UInt32 in
            Self.lastID &+= 1
            Self.pages[Self.lastID] = []
            return Self.lastID
        }
        let page = loom_text_pixels(id, language, picture.gray, picture.gray.count, width, height) { id, line, place, text in
            HostTextReader.add(WindowsTextWord(text: String(cString: text), frame: CGRect(
                x: Double(place.x), y: Double(place.y), width: Double(place.width), height: Double(place.height)
            )), to: Int(line), of: id)
        }
        let lines = Self.lock.withLock { Self.pages.removeValue(forKey: id) }
        return page.read ? WindowsTextPage(lines: lines ?? [], angle: page.angle) : nil
    }

    private static func add(_ word: WindowsTextWord, to line: Int, of id: UInt32) {
        lock.withLock {
            guard var lines = pages.removeValue(forKey: id) else { return }
            while lines.count <= line { lines.append([]) }
            lines[line].append(word)
            pages[id] = lines
        }
    }
}
#endif

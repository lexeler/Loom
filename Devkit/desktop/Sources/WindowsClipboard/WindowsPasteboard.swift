#if LOOM_PLATFORM_SERVICES
import Foundation
import PlatformServices
import PlatformWindows

final class WindowsPasteboard: PlatformPasteboard {
    typealias Kind = PlatformPasteboardType
    private let board: Clipboard
    private let lock = NSLock()
    private var declared: [Kind] = []
    private var revision: Int?
    private var requiresConcealment = false
    private static let telegramText = Kind("TelegramTextPboardType")
    private static let concealmentMarker: [UInt8] = [0]
    private static let supported: [Kind] = [.fileURL, .fileNames, .png, telegramText, .url, .string, .concealed]

    init(_ board: Clipboard) { self.board = board }

    var changeCount: Int { board.changeCount }
    var hasString: Bool { string(forType: .string) != nil }
    var canReadImage: Bool { false }
    var filePaths: [String]? { board.paths }

    private func read<T>(_ kinds: [Kind] = supported, _ body: (Offer) -> T?) -> T? {
        board.snapshot { load in
            var offer = Offer()
            if kinds.contains(.fileURL) || kinds.contains(.fileNames) { offer.paths = load(.files).flatMap(WindowsFormat.paths) }
            if kinds.contains(.url) || kinds.contains(.string) {
                offer.text = load(.text).flatMap(WindowsFormat.string)?.replacingOccurrences(of: "\r\n", with: "\n")
                offer.link = load(.url).flatMap(WindowsFormat.string).flatMap(WindowsFormat.url)
            }
            if kinds.contains(.png) { offer.hasPNG = board.holds(.png) || board.holds(.bitmap) }
            if kinds.contains(Self.telegramText) { offer.hasTelegramText = load(.telegramText) != nil }
            if kinds.contains(.concealed) { offer.isConcealed = load(.concealed) != nil }
            return body(offer)
        }
    }

    private struct Offer {
        var text: String?
        var link: String?
        var paths: [String]?
        var hasPNG = false
        var hasTelegramText = false
        var isConcealed = false

        var url: String? { link ?? text.flatMap(WindowsFormat.inferredURL) }

        func has(_ kind: Kind) -> Bool {
            switch kind {
            case .fileURL, .fileNames: return paths != nil
            case .string: return text != nil || link != nil
            case .url: return url != nil
            case .png: return hasPNG
            case WindowsPasteboard.telegramText: return hasTelegramText
            case .concealed: return isConcealed
            default: return false
            }
        }
    }

    func availableType(from types: [Kind]) -> Kind? { read(types) { offer in types.first(where: offer.has) } }

    var types: [Kind] {
        lock.withLock {
            read { offer in
                let all = revision == changeCount ? declared : []
                return all + Self.supported.filter { !all.contains($0) && offer.has($0) }
            } ?? []
        }
    }

    var pasteboardItems: [PlatformPasteboardItem] {
        read { offer in
            let types = Self.supported.filter(offer.has)
            if let paths = offer.paths {
                return paths.map { PlatformPasteboardItem(types: types, fileURL: WindowsFormat.fileURL($0)) }
            }
            return types.isEmpty ? [] : [PlatformPasteboardItem(types: types, fileURL: nil)]
        } ?? []
    }

    func string(forType type: Kind) -> String? {
        read([type]) { offer in
            switch type {
            case .string: return offer.text ?? offer.link
            case .url: return offer.url
            case .fileURL: return offer.paths?.first.flatMap(WindowsFormat.fileURL)?.absoluteString
            default: return nil
            }
        }
    }

    func data(forType type: Kind) -> Data? {
        if type == .png { return board.png ?? board.read(.bitmap).flatMap { WindowsClipboardCodec.decodeDIBToPNG(Data($0)) } }
        if type == Self.telegramText { return board.read(.telegramText).map { Data($0) } }
        if type == .fileNames, let filePaths {
            return try? PropertyListSerialization.data(fromPropertyList: filePaths, format: .binary, options: 0)
        }
        return string(forType: type).map { Data($0.utf8) }
    }

    func clearContents() -> Int { declareTypes([]) }

    func declareTypes(_ types: [Kind]) -> Int {
        lock.withLock {
            let conceals = types.contains(.concealed)
            let offers: [Format: [UInt8]] = conceals ? [.concealed: Self.concealmentMarker] : [:]
            if let next = board.publish(offers) {
                revision = next
                requiresConcealment = conceals
                declared = types.filter(Self.supported.contains)
            } else if conceals {
                revision = nil
                requiresConcealment = true
                declared = []
            }
            return changeCount
        }
    }

    func addTypes(_ types: [Kind]) -> Int {
        lock.withLock {
            let addsConcealment = types.contains(.concealed) && !requiresConcealment
            if addsConcealment { requiresConcealment = true }
            guard revision == changeCount else { return changeCount }
            if addsConcealment {
                revision = board.update(.concealed, bytes: Self.concealmentMarker, revision: revision)
                guard revision != nil else { return changeCount }
            }
            for kind in types where Self.supported.contains(kind) && !declared.contains(kind) { declared.append(kind) }
            return changeCount
        }
    }

    private func set(_ kind: Format, _ bytes: [UInt8]?) -> Bool {
        lock.withLock {
            if kind == .concealed {
                requiresConcealment = true
            } else if requiresConcealment, revision == nil {
                return false
            }
            guard let next = board.update(kind, bytes: bytes, revision: revision) else {
                if kind == .concealed { revision = nil }
                return false
            }
            revision = next
            return true
        }
    }

    func setString(_ string: String, forType type: Kind) -> Bool {
        switch type {
        case .string:
            guard let bytes = WindowsFormat.text(string) else { return false }
            return set(.text, bytes)
        case .url:
            guard let url = WindowsFormat.url(string), let bytes = WindowsFormat.wide(url, limit: Format.url.limit) else { return false }
            return set(.url, bytes)
        case .fileURL:
            guard let url = URL(string: string), let path = WindowsFormat.path(url), let bytes = WindowsFormat.drop([path]) else { return false }
            return set(.files, bytes)
        case .concealed:
            return set(.concealed, Self.concealmentMarker)
        default: return false
        }
    }

    func setData(_ data: Data?, forType type: Kind) -> Bool {
        if type == .concealed { return set(.concealed, Self.concealmentMarker) }
        if type == .png || type == Self.telegramText {
            let kind: Format = type == .png ? .png : .telegramText
            guard let data else { return set(kind, nil) }
            guard !data.isEmpty, data.count <= kind.limit else { return false }
            return set(kind, Array(data))
        }
        guard let data, data.count <= Format.text.limit * 2, let value = String(data: data, encoding: .utf8) else { return false }
        return setString(value, forType: type)
    }

    func copyText(_ text: String) -> Bool {
        guard let bytes = WindowsFormat.text(text) else { return false }
        return replace([.text: bytes])
    }

    func writeFileURLs(_ urls: [URL]) -> Bool {
        write(fileURLs: urls, images: [])
    }

    private func replace(_ offers: [Format: [UInt8]]) -> Bool {
        lock.withLock {
            guard let next = board.publish(offers) else { return false }
            revision = next
            declared = []
            requiresConcealment = false
            return true
        }
    }

    func copyImage(_ image: PlatformImage) -> Bool {
        write(fileURLs: [], images: [image])
    }

    func write(fileURLs: [URL], images: [PlatformImage]) -> Bool {
        guard images.count <= 1, !fileURLs.isEmpty || !images.isEmpty else { return false }
        var offers: [Format: [UInt8]] = [:]
        if !fileURLs.isEmpty {
            guard fileURLs.count <= 4096 else { return false }
            let paths = fileURLs.compactMap(WindowsFormat.path)
            guard paths.count == fileURLs.count, let bytes = WindowsFormat.drop(paths) else { return false }
            offers[.files] = bytes
        }
        if let image = images.first {
            guard let pixels = image.pixels(width: image.width, height: image.height, colorSpace: .sRGB),
                  let data = PlatformPNG.encode(width: image.width, height: image.height, premultipliedRGBA: Array(pixels.premultipliedRGBA)),
                  !data.isEmpty, data.count <= Format.png.limit else { return false }
            offers[.png] = Array(data)
        }
        return replace(offers)
    }
}
#endif

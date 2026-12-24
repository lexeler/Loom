import Foundation
import LoomCore

final class LoomSharedTextBoxes {
    struct Key: Hashable {
        let palette: Int
        let text: TextKey
        let width: CGFloat
    }

    static let shared = LoomSharedTextBoxes(limit: 1024)

    private let limit: Int
    private struct Entry {
        let hash: Int
        let palette: Int
        let width: CGFloat
        weak var box: TextBox?
    }
    private var index = TextBoxIndex()
    private var entries: [Entry] = []
    private var head = 0
    private let lock = NSLock()

    init(limit: Int) { self.limit = limit }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    private func match(_ key: Key, hash: Int) -> Int32? {
        index.find(hash) { i in
            guard entries[i].palette == key.palette, entries[i].width == key.width, let box = entries[i].box else { return false }
            return box.key == key.text
        }
    }

    func get(_ key: Key) -> TextBox? {
        let hash = key.hashValue
        lock.lock()
        defer { lock.unlock() }
        guard let i = match(key, hash: hash) else { return nil }
        return entries[Int(i)].box
    }

    func set(_ key: Key, _ box: TextBox) {
        let hash = key.hashValue
        lock.lock()
        defer { lock.unlock() }
        guard limit > 0 else { return }
        let entry = Entry(hash: hash, palette: key.palette, width: key.width, box: box)
        var vacant: Int?
        if let i = index.find(hash, matching: { i in
            guard let current = entries[i].box else {
                vacant = i
                return false
            }
            return entries[i].palette == key.palette && entries[i].width == key.width && current.key == key.text
        }) {
            entries[Int(i)].box = box
            return
        }
        if let vacant {
            entries[vacant] = entry
            return
        }
        let i: Int
        if entries.count < limit {
            i = entries.count
            entries.append(entry)
        } else {
            i = head
            index.remove(Int32(i), hash: entries[i].hash)
            entries[i] = entry
            head = (head + 1) % limit
        }
        index.insert(Int32(i), hash: hash)
    }

    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        index = TextBoxIndex()
        entries.removeAll()
        head = 0
    }

    private static let paletteLock = NSLock()
    private static var lastPalette: (colors: [String: LoomColor], fonts: [String: (CGFloat, String)], nativeFonts: [String: LoomFont], family: LoomFontFamily?, dark: Bool, key: Int)?

    static func palette(_ theme: LoomTheme) -> Int {
        paletteLock.lock()
        defer { paletteLock.unlock() }
        if let last = lastPalette, last.dark == theme.isDark, last.colors == theme.colors, last.nativeFonts == theme.nativeFonts, last.family == theme.fontFamily, last.fonts.count == theme.fontSizes.count,
           last.fonts.allSatisfy({ k, v in theme.fontSizes[k].map { $0.0 == v.0 && $0.1 == v.1 } ?? false }) {
            return last.key
        }
        let key = hash(theme)
        lastPalette = (theme.colors, theme.fontSizes, theme.nativeFonts, theme.fontFamily, theme.isDark, key)
        return key
    }

    private static func hash(_ theme: LoomTheme) -> Int {
        var colorHash = 0
        for (k, c) in theme.colors {
            var h = Hasher()
            h.combine(k)
            if let comps = c.components { for v in comps { h.combine(v) } }
            colorHash = colorHash &+ h.finalize()
        }
        var fontHash = 0
        for (k, f) in theme.fontSizes {
            var h = Hasher()
            h.combine(k)
            h.combine(f.0)
            h.combine(f.1)
            fontHash = fontHash &+ h.finalize()
        }
        var h = Hasher()
        h.combine(colorHash)
        h.combine(fontHash)
        h.combine(theme.nativeFonts)
        h.combine(theme.fontFamily)
        h.combine(theme.isDark)
        return h.finalize()
    }
}

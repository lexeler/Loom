import Foundation
import LoomUI

enum LoomThemeArtifact {
    struct Decoded {
        let colors: [String: (UInt32, CGFloat)]
        let fonts: [String: (CGFloat, String)]?
        let isDark: Bool
    }

    static func hex(_ p: [CGFloat]) -> String? {
        guard p.count >= 3 else { return nil }
        let a = p.count > 3 ? p[3] : 1
        return String(format: "#%02x%02x%02x%02x", Int(round(p[0] * 255)), Int(round(p[1] * 255)), Int(round(p[2] * 255)), Int(round(a * 255)))
    }

    static func exported(colors: [String: String], fontSizes: [String: (CGFloat, String)], isDark: Bool) -> [String: Any] {
        var fonts: [String: [Any]] = [:]
        for (name, font) in fontSizes { fonts[name] = [Double(font.0), font.1] }
        return ["colors": colors, "fonts": fonts, "isDark": isDark]
    }

    static func decode(_ exported: [String: Any]) -> Decoded? {
        guard let colors = exported["colors"] as? [String: String] else { return nil }
        var rgbColors: [String: (UInt32, CGFloat)] = [:]
        for (name, hex) in colors {
            guard hex.hasPrefix("#"), hex.count == 7 || hex.count == 9, let value = UInt32(hex.dropFirst(), radix: 16) else { continue }
            let has8 = hex.count == 9
            let rgb = has8 ? value >> 8 : value
            rgbColors[name] = (rgb, has8 ? CGFloat(value & 0xff) / 255 : 1)
        }
        var fonts: [String: (CGFloat, String)]? = nil
        if let raw = exported["fonts"] as? [String: [Any]] {
            var f: [String: (CGFloat, String)] = [:]
            for (name, pair) in raw {
                if pair.count == 2, let size = (pair[0] as? NSNumber)?.doubleValue, let weight = pair[1] as? String { f[name] = (CGFloat(size), weight) }
            }
            fonts = f
        }
        let isDark = exported["isDark"] as? Bool ?? false
        return Decoded(colors: rgbColors, fonts: fonts, isDark: isDark)
    }

    static func orderedPayloads(_ json: [String: Any]) -> [(name: String, payload: [String: Any])] {
        let order = json["order"] as? [String] ?? json.keys.sorted()
        return order.compactMap { name in
            guard let payload = json[name] as? [String: Any] else { return nil }
            return (name, payload)
        }
    }

    static func export(_ themes: [(name: String, payload: [String: Any])], to directory: URL, imageNames: [String], png: ((String) -> Data?)?) {
        var out: [String: Any] = [:]
        for t in themes { out[t.name] = t.payload }
        out["order"] = themes.map { $0.name }
        guard let data = try? JSONSerialization.data(withJSONObject: out, options: [.prettyPrinted, .sortedKeys]) else { return }
        let images = directory.appendingPathComponent("images")
        let themesFile = directory.appendingPathComponent("themes.json")
        if (try? Data(contentsOf: themesFile)) == data, let existing = try? FileManager.default.contentsOfDirectory(atPath: images.path), Set(existing).isSuperset(of: imageNames.map { $0 + ".png" }) {
            return
        }
        try? FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        try? data.write(to: themesFile, options: .atomic)
        guard let png else { return }
        for name in imageNames {
            guard let data = png(name) else { continue }
            try? data.write(to: images.appendingPathComponent(name + ".png"), options: .atomic)
        }
    }

    static func exportedImageNames(in directory: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.appendingPathComponent("images").path)) ?? [])
            .filter { $0.hasSuffix(".png") }.map { String($0.dropLast(4)) }.sorted()
    }

    static func themes(in directory: URL) -> [(name: String, theme: LoomTheme)] {
        guard let json = (try? LoomPortableJSON.read(directory.appendingPathComponent("themes.json")))?.json as? [String: Any] else { return [] }
        return orderedPayloads(json).compactMap { name, payload in LoomTheme(exported: payload).map { (name, $0) } }
    }
}

extension LoomTheme {
    public init?(exported: [String: Any]) {
        guard let decoded = LoomThemeArtifact.decode(exported) else { return nil }
        var cg = decoded.colors.mapValues { LoomTheme.rgb($0.0, $0.1) }
        for (name, color) in LoomTheme.systemColors(dark: decoded.isDark) where cg[name] == nil { cg[name] = color }
        self.init(colors: cg, fontSizes: decoded.fonts, isDark: decoded.isDark)
    }
}

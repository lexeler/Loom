#if LOOM_PORTABLE
import Foundation

public enum LoomAssets {
    public static var catalog: URL? = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("Assets.xcassets", isDirectory: true)

    private struct Contents: Decodable {
        struct Item: Decodable { let filename: String? }
        let data: [Item]
    }

    public static func data(_ name: String) -> Data? {
        guard isPlain(name), let catalog else { return nil }
        let folder = catalog.appendingPathComponent(name + ".dataset", isDirectory: true)
        guard let index = try? Data(contentsOf: folder.appendingPathComponent("Contents.json")),
              let contents = try? JSONDecoder().decode(Contents.self, from: index),
              let file = contents.data.compactMap(\.filename).first, isPlain(file) else { return nil }
        return try? Data(contentsOf: folder.appendingPathComponent(file))
    }

    static func isPlain(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.unicodeScalars.contains { $0 == "/" || $0 == "\\" || $0 == ":" || $0 == "\0" }
    }
}
#endif

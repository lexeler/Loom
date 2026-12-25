import Foundation
import LoomCore
import LoomRenderer

enum DemoScreens {
    static func list(_ base: URL) throws -> [(title: String, file: URL)] {
        var screens: [(title: String, file: URL)] = [("Welcome", base.appendingPathComponent("demo/welcome.loom")), ("Text input", base.appendingPathComponent("demo/input.loom")), ("Liquid Glass", base.appendingPathComponent("demo/glass.loom"))]
        #if !os(Android)
        screens += [("Modals and popovers", base.appendingPathComponent("demo/cards.loom")), ("Pages", base.appendingPathComponent("demo/pages.loom")), ("Sections", base.appendingPathComponent("demo/sections.loom"))]
        #endif
        if FileManager.default.fileExists(atPath: base.appendingPathComponent("assets/prelude/prelude.loom").path) {
            let known = try Options.defaults(base.appendingPathComponent("fixtures/desktop.json"))
            screens = known.map { ($0.value.title ?? $0.key, base.appendingPathComponent("fixtures/\($0.key).loom")) }.sorted { $0.title < $1.title } + screens
        }
        return screens
    }

    static func value(_ screens: [(title: String, file: URL)]) -> Value {
        .list(screens.enumerated().map { .record(["id": .int($0.offset), "title": .string($0.element.title), "detail": .string($0.element.file.lastPathComponent)]) })
    }
}

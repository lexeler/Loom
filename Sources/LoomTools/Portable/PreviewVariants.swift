import Foundation
@_spi(LoomTools) import LoomUI

public struct LoomPreviewSkin {
    public let prelude: String
    public let style: (LoomUIContext) -> LoomUIContext
    public init(prelude: String, style: @escaping (LoomUIContext) -> LoomUIContext) {
        self.prelude = prelude
        self.style = style
    }
}

public struct LoomPreviewSheet {
    public typealias Row = [String: Any]
    public struct Candidate {
        public let source: String
        public let skin: String
        public let scenario: LoomScenario
        public let label: String
        public let scale: CGFloat

        public init(source: String, skin: String, scenario: LoomScenario, label: String, scale: CGFloat) {
            self.source = source
            self.skin = skin
            self.scenario = scenario
            self.label = label
            self.scale = scale
        }
    }

    public static func decodeVariants(_ text: String) throws -> [Row] {
        let data: Data
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("[") {
            data = Data(text.utf8)
        } else {
            let url = URL(fileURLWithPath: text)
            if FileManager.default.fileExists(atPath: url.path) {
                data = try Data(contentsOf: url)
            } else {
                data = Data(text.utf8)
            }
        }
        guard let rows = try? JSONSerialization.jsonObject(with: data) as? [Row] else {
            throw LoomToolError("Expected a JSON array of preview variants")
        }
        return rows
    }

    public static func candidates(_ variants: [Row], source: String, scenarios: LoomScenarioFile?, skins: [String],
                                  edit: ([Row], String) throws -> String) throws -> [Candidate] {
        guard !variants.isEmpty, variants.count <= 12 else { throw LoomToolError("Expected 1 to 12 variants") }
        var result = [Candidate]()
        for item in variants {
            let key = item["skin"] as? String ?? "builtin"
            let theme = item["theme"] as? String
            guard key == "builtin" || key == "all" || skins.contains(key), theme.map({ ["light", "dark", "both"].contains($0) }) ?? true else {
                throw LoomToolError("Unknown skin or theme")
            }
            let scale = (item["scale"] as? NSNumber)?.doubleValue ?? 1
            var scenario = try scenarios?.resolve(item["scenario"] as? String) ?? LoomScenario()
            scenario.width = (item["width"] as? NSNumber)?.doubleValue ?? scenario.width
            scenario.height = (item["height"] as? NSNumber)?.doubleValue ?? scenario.height
            guard (0.5...3).contains(scale), (1...2048).contains(scenario.width ?? 400),
                  (1...2048).contains(scenario.height ?? 700) else { throw LoomToolError("Scale must be 0.5–3 and dimensions 1–2048") }
            var text = source
            if let edits = item["edits"] {
                guard let changes = edits as? [Row], !changes.isEmpty else { throw LoomToolError("Expected candidate edits") }
                text = try edit(changes, source)
            }
            let themes = theme == "both" ? ["light", "dark"] : [theme ?? scenario.theme ?? "light"]
            for skin in key == "all" ? ["builtin"] + skins.sorted() : [key] {
                for name in themes {
                    guard result.count < 12 else { throw LoomToolError("Expanded sheet exceeds 12 variants") }
                    scenario.theme = name
                    let title = String((item["label"] as? String ?? "").prefix(48))
                    let label = [title, skin, name].filter { !$0.isEmpty }.joined(separator: " · ")
                    result.append(Candidate(source: text, skin: skin, scenario: scenario, label: label, scale: scale))
                }
            }
        }
        return result
    }

    public static func tileLabel(for candidate: Candidate, size: CGSize) -> String {
        candidate.label + " · \(Int(size.width))×\(Int(size.height)) @\(candidate.scale)x"
    }

    public static func variantReports(for tiles: [(label: String, rows: [Row])]) -> [Row] {
        guard let first = tiles.first else { return [] }
        return tiles.enumerated().map { index, tile in
            ["label": tile.label, "changes": index == 0 ? [] : LoomElementDiff.compare(first.rows, tile.rows, limit: 25)]
        }
    }

    public static func reply(reports: [Row], layout: PreviewSheetLayout, output: URL?, pngData: Data) throws -> Row {
        var result: Row = ["variants": reports, "width": layout.width, "height": layout.height]
        if let output {
            try pngData.write(to: output, options: .atomic)
            result["png"] = output.path
        } else {
            guard pngData.count <= 2 << 20 else { throw LoomToolError("Reduce the preview size or number of variants") }
            result["images"] = [["base64": pngData.base64EncodedString()]]
        }
        return result
    }
}

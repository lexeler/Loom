import LoomCore

enum EditorBarAction: Equatable {
    case preset(LoomPreviewDevicePreset), scenario(String), tool(LoomDemoTool)
    case bounds, performance, keys, breakpoint(String?), separator
    typealias Row = (action: Self, entry: LoomMenuEntry, checked: Bool)

    func row(_ title: String, _ checked: Bool) -> Row {
        let data: Value = ["title": .string(title), "checked": .bool(checked), "separator": .bool(self == .separator)]
        return (self, LoomMenuEntry(title: title, separator: self == .separator, data: data), checked)
    }

    static func presets(_ selected: LoomPreviewDevicePreset) -> [Row] {
        var items: [Row] = []
        for device in LoomPreviewDevicePreset.allCases {
            let suffix = device.size.map { $0.height > 0 ? "  (\(Int($0.width))×\(Int($0.height)))" : "  (\(Int($0.width)) pt)" } ?? ""
            items.append(preset(device).row(device.title + suffix, device == selected))
            if device == .wide640 { items.append(separator.row("", false)) }
        }
        return items
    }

    static func scenarios(_ names: [String], selected: String) -> [Row] {
        (["Live state"] + names).map { scenario($0).row($0, $0 == selected) }
    }

    static func tools(_ selected: LoomDemoTool?) -> [Row] {
        let tools: [LoomDemoTool] = [.properties, .presentation, .accessibility, .store, .sources, .tasks, .snapshots, .replay, .agent]
        return tools.map { tool($0).row($0.title, $0 == selected) }
    }

    static func options(bounds: Bool, performance: Bool, keys: Bool, handlers: [Handler], breakpoints: Set<Int32>) -> [Row] {
        let toggles = [Self.bounds.row("Show Bounds Overlay", bounds), Self.performance.row("Show Performance HUD", performance), Self.keys.row("Show Localization Keys", keys)]
        guard !handlers.isEmpty else { return toggles }
        return toggles + [separator.row("", false), breakpoint(nil).row("No Breakpoint", breakpoints.isEmpty)]
            + handlers.map { breakpoint($0.name).row("Break on \($0.name)", breakpoints.contains($0.action)) }
    }
}

import Foundation

enum LinuxDeviceModel {
    private static let placeholders = ["system product name", "product name", "to be filled", "default string", "o.e.m", "oem", "not applicable", "not specified", "undefined", "invalid", "none", "unknown"]
    private static let portables: Set = [8, 9, 10, 14, 31, 32], desktops: Set = [3, 4, 5, 6, 7, 13, 15, 16, 35]

    static let current = name { try? String(contentsOfFile: "/sys/class/dmi/id/" + $0, encoding: .utf8) }

    static func name(_ read: (String) -> String?) -> String {
        for field in ["product_name", "product_family", "board_name"] {
            let words = (read(field) ?? "").components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
            if words.count > 1, !placeholders.contains(where: words.lowercased().hasPrefix) { return String(words.prefix(64)) }
        }
        let chassis = read("chassis_type").flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
        return portables.contains(chassis) ? "Laptop" : desktops.contains(chassis) ? "Desktop" : "Linux"
    }
}

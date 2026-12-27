import Foundation

enum CheckExemptions {
    static let names: [String] = [
        "fixed-text", "frame-work", "animated-layout", "eager-loop", "unscrolled-list", "row-height", "row-effect", "unsized-picture",
        "frame-padding", "dropped-modifiers", "invisible-button", "text-transition", "idle-clock", "timeline-end",
        "repeated-search", "string-escape", "bad-constant", "terrain-static", "svg",
    ]
    static let form = "// loom check: allow <check>: <reason>"
    private static let marker = "loom check:"

    struct Exemption {
        let line: Int
        let column: Int
        let name: String
        let reason: String
        let ownLine: Bool
        var isValid: Bool { !reason.isEmpty && names.contains(name) }
    }

    static func scan(_ text: String) -> [Exemption] {
        guard text.range(of: marker) != nil else { return [] }
        var found: [Exemption] = []
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            guard let mark = line.range(of: marker), let slashes = line[..<mark.lowerBound].range(of: "//", options: .backwards),
                  line[slashes.upperBound..<mark.lowerBound].allSatisfy({ $0 == " " || $0 == "\t" }),
                  line[..<slashes.lowerBound].filter({ $0 == "\"" }).count % 2 == 0 else { continue }
            let before = line[..<slashes.lowerBound]
            let column = before.utf8.count + 1
            var rest = line[mark.upperBound...].trimmingCharacters(in: .whitespaces)
            var name = "", reason = ""
            if rest.hasPrefix("allow"), rest.dropFirst(5).first.map({ $0 == " " || $0 == "\t" }) ?? false {
                rest = String(rest.dropFirst(5)).trimmingCharacters(in: .whitespaces)
                if let colon = rest.firstIndex(of: ":") {
                    name = rest[..<colon].trimmingCharacters(in: .whitespaces)
                    reason = rest[rest.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                } else {
                    name = rest
                }
            }
            found.append(Exemption(line: index + 1, column: column, name: name, reason: reason, ownLine: before.allSatisfy { $0 == " " || $0 == "\t" }))
        }
        return found
    }

    static func apply(to issues: [LoomCheckIssue], file: String, text: String?, source: (String) -> String?) -> [LoomCheckIssue] {
        let own = text.map(scan) ?? []
        guard !own.isEmpty || issues.contains(where: { $0.check != nil && $0.file != file }) else { return issues }
        var others: [String: [Exemption]] = [:]
        var used = Set<Int>()
        var kept: [LoomCheckIssue] = []
        for issue in issues {
            guard issue.severity == "warning", let name = issue.check, let line = issue.line else { kept.append(issue); continue }
            let list: [Exemption]
            if issue.file == file {
                list = own
            } else {
                if others[issue.file] == nil { others[issue.file] = source(issue.file).map(scan) ?? [] }
                list = others[issue.file] ?? []
            }
            if let hit = list.firstIndex(where: { $0.isValid && $0.name == name && ($0.line == line || ($0.ownLine && $0.line + 1 == line)) }) {
                if issue.file == file { used.insert(hit) }
            } else {
                kept.append(issue)
            }
        }
        for (index, exemption) in own.enumerated() where !used.contains(index) {
            let message: String
            if !exemption.name.isEmpty, exemption.reason.isEmpty {
                message = "This exemption has no reason. Say why the place is right on purpose: \(form) (loom docs troubleshooting)"
            } else if exemption.name.isEmpty {
                message = "This exemption is not written as \(form) (loom docs troubleshooting)"
            } else if !names.contains(exemption.name) {
                message = "This exemption names \(exemption.name), which is not a check that has a place. The checks are \(names.joined(separator: ", ")) (loom docs troubleshooting)"
            } else {
                message = "This exemption matches no \(exemption.name) warning on its line\(exemption.ownLine ? " or the next" : ""), so it can go (loom docs troubleshooting)"
            }
            kept.append(LoomCheckIssue(file: file, line: exemption.line, column: exemption.column, severity: "warning", message: message))
        }
        return kept
    }
}

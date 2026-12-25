import Foundation
import LoomCompiler

/// `loomc check --fix`: writes the repairs that a check is certain about and leaves every other byte of the file alone.
///
/// A check gives a `CompileFix` (the text `old` at a UTF-16 offset becomes `new`). A repair is written only when
/// - the file has no error (an error elsewhere in the document may mean that the offsets are not what the check saw),
/// - the text at the place still is `old`,
/// - no other repair of the same file touches the same text.
/// Everything else is shown as before. A file without a repair is not opened for writing.
enum LoomCheckFix {
    struct Rewrite {
        var data: Data
        var applied: [CompileFix] = []
        var skipped: [(fix: CompileFix, reason: String)] = []
    }

    /// The new bytes of a file, or nil when it is not UTF-8. Identical repairs count once.
    static func rewrite(_ data: Data, with fixes: [CompileFix]) -> Rewrite? {
        guard let source = String(data: data, encoding: .utf8) else { return nil }
        let units = Array(source.utf16)
        let leading = data.starts(with: [0xEF, 0xBB, 0xBF]) && !source.hasPrefix("\u{FEFF}") ? 3 : 0
        var result = Rewrite(data: data)
        var unique: [CompileFix] = []
        for fix in fixes where !unique.contains(fix) { unique.append(fix) }
        var taken: [(start: Int, end: Int)] = []
        var chosen: [(fix: CompileFix, start: Int, end: Int)] = []
        for fix in unique.sorted(by: { ($0.offset, $0.old, $0.new) < ($1.offset, $1.old, $1.new) }) {
            let old = Array(fix.old.utf16), end = fix.offset + old.count
            guard fix.offset >= 0, end <= units.count, Array(units[fix.offset..<end]) == old else {
                result.skipped.append((fix, "the text there has changed"))
                continue
            }
            if taken.contains(where: { fix.offset < $0.end && $0.start < end || fix.offset == $0.start }) {
                result.skipped.append((fix, "another repair of the same place comes first"))
                continue
            }
            taken.append((fix.offset, end))
            chosen.append((fix, fix.offset, end))
        }
        guard !chosen.isEmpty else { return result }
        func byte(_ offset: Int) -> Int { leading + String(decoding: units[0..<offset], as: UTF16.self).utf8.count }
        var out = [UInt8](data)
        for edit in chosen.reversed() {
            let start = byte(edit.start), end = start + edit.fix.old.utf8.count
            out.replaceSubrange(start..<end, with: Array(edit.fix.new.utf8))
        }
        result.data = Data(out)
        result.applied = chosen.map(\.fix)
        return result
    }

    private static func key(_ path: String) -> String { URL(fileURLWithPath: path).standardizedFileURL.path }

    static func apply(to report: LoomCheckReport, checkAgain: () throws -> LoomCheckReport) throws -> LoomCheckReport {
        let fixable = report.issues.filter { $0.fix != nil }
        guard !fixable.isEmpty else { return report.adding(notes: ["--fix: nothing to repair"], fixed: []) }
        let broken = Set(report.issues.filter { $0.severity == "error" }.map { key($0.file) })
        var byFile: [String: [LoomCheckIssue]] = [:]
        var order: [String] = []
        var notes: [String] = []
        var failures: [LoomCheckIssue] = []
        for issue in fixable {
            let file = key(issue.file)
            if broken.contains(file) {
                if byFile[file] == nil { notes.append("--fix: \(issue.file) has an error, so nothing was written to it"); byFile[file] = [] }
                continue
            }
            if byFile[file] == nil { order.append(file) }
            byFile[file, default: []].append(issue)
        }
        var fixed: [String] = []
        var fixedFiles = 0
        for file in order {
            let issues = byFile[file] ?? []
            let url = URL(fileURLWithPath: file).resolvingSymlinksInPath()
            guard let data = try? Data(contentsOf: url), let rewritten = rewrite(data, with: issues.compactMap(\.fix)) else {
                notes.append("--fix: \(file) could not be read as UTF-8 text, nothing was written to it")
                continue
            }
            for skipped in rewritten.skipped { notes.append("--fix: \(file) was not repaired at offset \(skipped.fix.offset): \(skipped.reason)") }
            guard !rewritten.applied.isEmpty else { continue }
            do {
                try rewritten.data.write(to: url, options: .atomic)
            } catch {
                failures.append(LoomCheckIssue(file: file, severity: "error", message: "--fix could not write this file: \(error.localizedDescription)"))
                continue
            }
            fixedFiles += 1
            for issue in issues where issue.fix.map(rewritten.applied.contains) == true {
                fixed.append("\(issue.file):\(issue.line ?? 0):\(issue.column ?? 0)")
            }
        }
        var next = report
        if !fixed.isEmpty { next = try checkAgain() }
        if !failures.isEmpty { next = next.adding(issues: failures) }
        var head = fixed.isEmpty ? [] : ["--fix: repaired \(fixed.count) place\(fixed.count == 1 ? "" : "s") in \(fixedFiles) file\(fixedFiles == 1 ? "" : "s")"]
        head += fixed.prefix(12).map { "  repaired \($0)" }
        return next.adding(notes: head + notes, fixed: fixed)
    }
}

extension LoomCheckReport {
    func adding(notes: [String], fixed: [String]) -> LoomCheckReport {
        LoomCheckReport(files: files, checked: checked, nodes: nodes, errors: errors, warnings: warnings, skipped: skipped, issues: issues,
                        message: (notes + [message]).joined(separator: "\n"), costs: costs, costLimits: costLimits,
                        costLimitSources: costLimitSources, costRegressions: costRegressions, fixed: fixed)
    }

    func adding(issues more: [LoomCheckIssue]) -> LoomCheckReport {
        LoomCheckReport(files: files, checked: checked, nodes: nodes, errors: errors + more.count, warnings: warnings, skipped: skipped,
                        issues: issues + more, message: ([message] + more.map(\.formattedLine)).joined(separator: "\n"), costs: costs,
                        costLimits: costLimits, costLimitSources: costLimitSources, costRegressions: costRegressions, fixed: fixed)
    }
}

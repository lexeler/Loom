import Foundation
#if os(Windows)
import WinSDK
#endif

enum SystemLocale {
    #if canImport(ObjectiveC)
    static var dates: Locale { .current }
    static var numbers: Locale { .current }
    #else
    enum Category: String {
        case dates = "LC_TIME"
        case numbers = "LC_NUMERIC"
    }

    static let dates = user(.dates)
    static let numbers = user(.numbers)

    private static func user(_ category: Category) -> Locale {
        #if os(Windows)
        var name = [WCHAR](repeating: 0, count: Int(LOCALE_NAME_MAX_LENGTH))
        guard GetUserDefaultLocaleName(&name, Int32(name.count)) > 0 else { return .current }
        let text = String(decoding: name.prefix { $0 != 0 }, as: UTF16.self)
        return windows(text, time: category == .dates ? shortTime() : "") ?? .current
        #else
        return posix(category, in: ProcessInfo.processInfo.environment) ?? .current
        #endif
    }

    static func posix(_ category: Category, in environment: [String: String]) -> Locale? {
        guard let name = ["LC_ALL", category.rawValue, "LANG"].lazy.compactMap({ environment[$0] }).first(where: { !$0.isEmpty }) else { return nil }
        let parts = name.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        var fields = parts[0].prefix { $0 != "." }.split(separator: "_", omittingEmptySubsequences: false)
        if parts.count > 1, let script = ["latin": "Latn", "iqtelif": "Latn", "cyrillic": "Cyrl", "devanagari": "Deva"][parts[1].lowercased()] { fields.insert(Substring(script), at: 1) }
        return locale(fields)
    }

    #if os(Windows)
    private static func shortTime() -> String {
        var text = [WCHAR](repeating: 0, count: 80)
        guard GetLocaleInfoEx(nil, LCTYPE(LOCALE_SSHORTTIME), &text, Int32(text.count)) > 0 else { return "" }
        return String(decoding: text.prefix { $0 != 0 }, as: UTF16.self)
    }
    #endif

    static func windows(_ name: String, time: String = "") -> Locale? {
        guard let plain = locale(name.prefix { $0 != "_" }.split(separator: "-", omittingEmptySubsequences: false)) else { return nil }
        let wants24 = time.contains("H")
        guard !time.isEmpty, uses24Hours(plain) != wants24 else { return plain }
        let clocked = Locale(identifier: plain.identifier + "@hours=" + (wants24 ? "h23" : "h12"))
        return uses24Hours(clocked) == wants24 ? clocked : plain
    }

    private static func uses24Hours(_ locale: Locale) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.dateFormat.contains("H")
    }

    private static func locale(_ fields: [Substring]) -> Locale? {
        guard let language = fields.first, Locale.LanguageCode(String(language)).isISOLanguage,
              fields.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }) else { return nil }
        return Locale(identifier: fields.joined(separator: "-"))
    }
    #endif
}

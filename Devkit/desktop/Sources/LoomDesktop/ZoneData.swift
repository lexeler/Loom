#if os(Linux) || os(Windows)
import Foundation
import LoomRenderer
#if os(Windows)
import WinSDK
#endif

enum ZoneData {
    static let variable = "ICU_TIMEZONE_FILES_DIR"
    static let files = ["zoneinfo64.res", "metaZones.res", "timezoneTypes.res", "windowsZones.res"]

    static func names(_ key: String) -> Bool {
        #if os(Windows)
        key.uppercased() == variable
        #else
        key == variable
        #endif
    }

    static func install() { installed }

    private static let installed: Void = {
        guard !ProcessInfo.processInfo.environment.keys.contains(where: names), let program = Bundle.main.executableURL?.resolvingSymlinksInPath(),
              let folder = folder(for: program) ?? sources else { return }
        set(folder.path)
        if icuFindsFolder { _ = TimeZone.timeZoneDataVersion }
        set(nil)
    }()

    static func folder(for program: URL) -> URL? {
        let folder = program.deletingLastPathComponent().appendingPathComponent("zoneinfo")
        return files.allSatisfy { FileManager.default.isReadableFile(atPath: folder.appendingPathComponent($0).path) } ? folder : nil
    }

    private static var sources: URL? {
        #if DEBUG
        folder(for: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent())
        #else
        nil
        #endif
    }

    static var icuFindsFolder: Bool {
        #if os(Windows)
        var nameInCodePage = [CHAR](repeating: 0, count: 32_768)
        let count = Int(GetEnvironmentVariableA(variable, &nameInCodePage, DWORD(nameInCodePage.count)))
        let folder = Array(nameInCodePage.prefix(count))
        return !folder.isEmpty && !folder.contains(0x3B) && files.allSatisfy { GetFileAttributesA(folder + Array("\\\($0)".utf8CString)) != DWORD.max }
        #else
        ProcessInfo.processInfo.environment[variable]?.contains(":") == false
        #endif
    }

    static func set(_ path: String?) {
        #if os(Windows)
        _ = _wputenv_s(Array(variable.utf16) + [0], Array(path.map(short)?.utf16 ?? "".utf16) + [0])
        #else
        if let path { setenv(variable, path, 1) } else { unsetenv(variable) }
        #endif
    }

    #if os(Windows)
    private static func short(_ path: String) -> String {
        var name = [WCHAR](repeating: 0, count: 32_768)
        let count = GetShortPathNameW(Array(path.utf16) + [0], &name, DWORD(name.count))
        return count > 0 && count < name.count ? String(decoding: name.prefix(Int(count)), as: UTF16.self) : path
    }
    #endif
}
#endif

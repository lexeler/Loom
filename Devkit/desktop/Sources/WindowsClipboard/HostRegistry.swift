#if os(Windows) && LOOM_PLATFORM_SERVICES
import CLoomHost
import PlatformWindows
import WinSDK

final class HostRegistry: WindowsRegistryDriver {
    private static var isPackaged = false

    var hasPackageIdentity: Bool {
        Self.isPackaged = false
        loom_process_app(GetCurrentProcessId()) { _ in HostRegistry.isPackaged = true }
        return Self.isPackaged
    }

    func string(_ name: String, inUserKey key: String) -> String? {
        var value = [UInt16](repeating: 0, count: 4_096), size = DWORD(8_192)
        let status = RegGetValueW(HKEY_CURRENT_USER, wide(key), wide(name), DWORD(RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | RRF_NOEXPAND), nil, &value, &size)
        guard status == ERROR_SUCCESS else { return status == ERROR_MORE_DATA ? "" : nil }
        return String(decoding: value.prefix { $0 != 0 }, as: UTF16.self)
    }

    func setString(_ value: String, for name: String, inUserKey key: String) -> Bool {
        let text = wide(value)
        return RegSetKeyValueW(HKEY_CURRENT_USER, wide(key), wide(name), DWORD(REG_SZ), text, DWORD(text.count * 2)) == ERROR_SUCCESS
    }

    func associationsDidChange() { SHChangeNotify(SHCNE_ASSOCCHANGED, UINT(SHCNF_IDLIST), nil, nil) }

    private func wide(_ text: String) -> [UInt16] { Array(text.utf16) + [0] }
}
#endif

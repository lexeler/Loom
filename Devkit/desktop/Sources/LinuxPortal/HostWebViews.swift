import CLoomHost
import Foundation
import PlatformLinux
import PlatformServices

public final class HostWebViews: LinuxWebHost {
    public static var makePane: () -> HostWebPane? = { nil }
    private let helper: String
    private let folder: String

    init(helper: String, folder: String) { (self.helper, self.folder) = (helper, folder) }

    static func installed(environment: [String: String] = ProcessInfo.processInfo.environment, program: String? = Bundle.main.executablePath) -> HostWebViews? {
        let beside = program.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().deletingLastPathComponent().appendingPathComponent("loom-webkit").path }
        guard let helper = environment["LOOM_WEBKIT"] ?? beside, FileManager.default.isExecutableFile(atPath: helper) else { return nil }
        return HostWebViews(helper: helper, folder: "\(HostFiles.dataFolders(environment)[0])/\(HostLauncher.applicationID())/web")
    }

    private lazy var hasStarted = HostWebEngine.shared.start(helper)
    var isAvailable: Bool { hasStarted }

    var views: PlatformWebViews { LinuxWebViews(host: self, deliver: HostMainQueue.async) }

    public func open(_ setup: PlatformWebViewSetup, client: LinuxWebPageClient) -> LinuxWebPage? {
        HostWebEngine.shared.start(helper) ? HostWebPage(options(setup), pane: Self.makePane(), client: client) : nil
    }

    private func options(_ setup: PlatformWebViewSetup) -> [String: Any] {
        let store: String
        switch setup.store {
        case .shared: store = "shared"
        case .ephemeral: store = "private"
        case let .profile(id): store = id.uuidString.lowercased()
        }
        return [
            "folder": folder, "store": store, "message": setup.messageName, "schemes": setup.loaders.keys.map { $0.lowercased() }.sorted(),
            "inspectable": setup.isInspectable, "transparent": setup.isTransparent,
            "scripts": setup.scripts.map { ["source": $0.source, "end": $0.time == .documentEnd, "main": $0.mainFrameOnly] },
        ]
    }

    public func clearCache() { if HostWebEngine.shared.start(helper) { HostWebEngine.shared.send("clear", ["folder": folder]) } }
}

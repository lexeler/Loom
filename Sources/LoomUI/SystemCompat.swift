import Foundation
import LoomCore
import LoomCoreAnimationCA

public extension MTLDevice {
    var loomUnifiedMemory: Bool {
        if #available(macOS 10.15, *) { return hasUnifiedMemory }
        return false
    }
}

public extension ProcessInfo {
    var loomLowPowerMode: Bool {
        if #available(macOS 12.0, *) { return isLowPowerModeEnabled }
        return false
    }
}

extension LoomView {
    static var mainScreenRate: Int { LoomPlatformScreens.main.map { LoomFrameClock.benchRate ?? $0.frameRate } ?? 60 }
}

public func delay(_ delay: Double, onQueue queue: DispatchQueue = .main, closure: @escaping () -> Void) {
    queue.asyncAfter(deadline: .now() + delay, execute: closure)
}

public class WindowSaver: NSObject, NSCoding {
    public var rect: NSRect
    public let requiredName: String
    public var isFullScreen: Bool
    private static let archivedClassName = "TGUIKit.WindowSaver"
    private var pendingSave: DispatchWorkItem?

    public init(name: String, rect: NSRect, isFullScreen: Bool) {
        self.rect = rect
        requiredName = name
        self.isFullScreen = isFullScreen
    }

    required public init?(coder aDecoder: NSCoder) {
        guard let name = aDecoder.decodeObject(forKey: "name") as? String else { return nil }
        rect = aDecoder.decodeRect(forKey: "rect")
        requiredName = name
        isFullScreen = aDecoder.decodeBool(forKey: "isFullScreen")
    }

    public func encode(with aCoder: NSCoder) {
        aCoder.encode(rect, forKey: "rect")
        aCoder.encode(requiredName, forKey: "name")
        aCoder.encode(isFullScreen, forKey: "isFullScreen")
    }

    public static func find(name: String, frame: NSRect, isFullScreen: Bool) -> WindowSaver {
        let key = "window_saver_".appending(name)
        if let data = UserDefaults.standard.data(forKey: key), let saved = decode(data) {
            return saved
        }
        return WindowSaver(name: name, rect: frame, isFullScreen: isFullScreen)
    }

    public static func decode(_ data: Data) -> WindowSaver? {
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        unarchiver.requiresSecureCoding = false
        unarchiver.decodingFailurePolicy = .setErrorAndReturn
        unarchiver.setClass(WindowSaver.self, forClassName: archivedClassName)
        unarchiver.setClass(WindowSaver.self, forClassName: "_TtC7TGUIKit11WindowSaver")
        defer { unarchiver.finishDecoding() }
        return unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? WindowSaver
    }

    public func archivedData() -> Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: false)
        archiver.setClassName(Self.archivedClassName, for: WindowSaver.self)
        archiver.encode(self, forKey: NSKeyedArchiveRootObjectKey)
        return archiver.encodedData
    }

    public func save() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let user = UserDefaults.standard
            user.set(self.archivedData(), forKey: "window_saver_".appending(self.requiredName))
            user.synchronize()
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    deinit {
        pendingSave?.cancel()
    }
}

extension MTLCommandBuffer {
    var loomGPUSeconds: Double {
        guard #available(macOS 10.15, *) else { return 0 }
        return gpuEndTime - gpuStartTime
    }
}

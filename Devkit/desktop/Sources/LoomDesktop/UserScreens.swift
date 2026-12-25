#if LOOM_PORTABLE
import Foundation
@_spi(LoomDesktop) import LoomCompiler
import LoomCore
import LoomRenderer
import LoomUI

enum UserScreens {
    struct Served {
        let document: Document
        let libraries: LoomLibraries
    }

    private static let lock = NSLock()
    private static var rules: (limits: DecodeLimits, resources: (String) -> String?) = (DecodeLimits(), { _ in nil })
    private static let compiler: Void = {
        LoomCompilation.compileWithModules = compile
        LoomCompilation.compile = { try compile($0, $1, $2, $3, nil, nil) }
    }()

    static func serve(_ id: String, bundled: Document, from url: URL, prelude: Prelude, in folder: URL, with components: LoomUserPrelude = LoomUserPrelude(), patience: TimeInterval = 10) -> Served {
        let file = LoomScreenBuild.sourceFile(url), screens = file.deletingLastPathComponent()
        let own = LoomSVG.fileResolver(base: screens), mine = LoomSVG.fileResolver(base: folder)
        var resolver = LoomScreenResolver(directory: folder, prelude: prelude.text.isEmpty ? nil : prelude.text)
        resolver.libraries = prelude.libraries
        resolver.grantsAppAccess = true
        resolver.baselineSource = { $0 == id ? file : nil }
        resolver.userPrelude = components
        if let reason = resolver.componentsProblem { Log.warn("components.loom is not used: \(reason)") }
        if resolver.overrideURL(id: id) != nil, let reason = resolver.changeRefusal(id: id, bundled: bundled) { Log.warn(reason) }
        if resolver.overrideURL(id: id) == nil {
            let modules = LoomScreenBuild.moduleFiles(root: LoomScreenBuild.moduleRoot(from: screens))
            useCompiler(.bundled) { own($0) ?? mine($0) }
            components.install(resolver: resolver, abi: "LoomDesktop", cacheDirectory: nil, servedKey: { _ in "" }, screens: { done in
                done([LoomUserPrelude.Screen(id: id, sourceID: file.path, modules: modules) { try? Data(contentsOf: file) }])
            })
            guard settles(components, patience) else {
                Log.warn("\(id): the components in \(folder.path) took too long to compile")
                return Served(document: bundled, libraries: prelude.libraries)
            }
        }
        useCompiler(DecodeLimits()) { mine($0) ?? own($0) }
        let (document, origin) = resolver.resolve(id: id, bundled: bundled)
        switch origin {
        case let .rejectedOverride(url, reason), let .userPreludeFallback(url, reason): Log.warn("\(id): \(url.lastPathComponent) is not used: \(reason)")
        case .bundled, .skin, .override, .userPrelude: break
        }
        return Served(document: document, libraries: origin.isUserChange ? resolver.overrideLibraries : prelude.libraries)
    }

    private static func settles(_ components: LoomUserPrelude, _ patience: TimeInterval) -> Bool {
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            if components.waitUntilIdle(timeout: patience) { done.signal() }
        }
        return done.wait(timeout: .now() + patience) == .success
    }

    private static func useCompiler(_ limits: DecodeLimits, resources: @escaping (String) -> String?) {
        lock.lock()
        rules = (limits, resources)
        lock.unlock()
        _ = compiler
    }

    private static func compile(_ source: String, _ prelude: String?, _ libraries: LoomLibraries?, _ trust: LoomTrust, _ modules: LoomModuleResolver?, _ sourceID: String?) throws -> (document: Document, sourceMap: [Int32: Range<Int>]) {
        lock.lock()
        let (limits, resources) = rules
        lock.unlock()
        let (document, map) = try LoomCompiler.compileWithSourceMap(source, prelude: prelude, libraries: libraries, trust: trust, resources: resources, modules: modules, sourceID: sourceID)
        var checked = try Document(data: document.encoded(), limits: limits)
        checked.symbols = document.symbols
        return (checked, map)
    }
}
#endif

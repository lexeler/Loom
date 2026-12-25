import Foundation
import LoomCore
@_spi(LoomTools) import LoomUI

extension LoomDeveloperTools {
    func measureBudget(_ document: Document, file: URL?, scenario: LoomScenario, registry: LoomLibraries, trust: LoomTrust, repetitions: Int = 3, preview: LoomUIContext? = nil) throws -> [String: Any] {
        let policy = try LoomScreenBudget(document, file: file)
        let context = preview ?? context(for: scenario)
        func open() throws -> LoomDeveloperSession {
            try LoomDeveloperSession(document, context: context, registry: registry, scenario: scenario, diagnostics: nil, recordCalls: false, trust: trust)
        }
        try autoreleasepool { _ = try open() }
        var scrolled = false
        let samples = try (0..<repetitions).map { _ in
            try autoreleasepool { () throws -> [String: Double] in
                LoomProcessLoad.commitFrame()
                let memory = LoomProcessLoad.footprintKB()
                let cpu = LoomProcessLoad.cpuMilliseconds()
                let start = LoomHostClock.now
                let session = try open()
                LoomProcessLoad.commitFrame()
                let first = (LoomHostClock.now - start) * 1000
                var peak = LoomProcessLoad.footprintKB()
                try session.playScenario()
                var frames = [Double]()
                func frame(_ action: () throws -> Void) rethrows {
                    let begin = LoomHostClock.now
                    try action()
                    LoomProcessLoad.commitFrame()
                    frames.append((LoomHostClock.now - begin) * 1000)
                    peak = max(peak, LoomProcessLoad.footprintKB())
                }
                let view = session.view
                if let scroll = view.elements(where: { $0.kind == .scroll && $0.maxScrollOffset > 0 && view.automationVisible($0) }, limit: 1).first {
                    scrolled = true
                    for step in 0..<12 {
                        frame { view.scroll(scroll, by: step < 6 ? 37 : -37); view.updateNow() }
                    }
                }
                if scenario.update.isEmpty {
                    var next: LoomDeveloperSession?
                    try frame { next = try open() }
                    withExtendedLifetime(next) {}
                } else { try frame { try session.set(scenario.update) } }
                let cpuTime = LoomProcessLoad.cpuMilliseconds() - cpu
                var values = ["cpuMs": cpuTime, "firstFrameMs": first, "prepareMs": session.prepareMs,
                              "frameMs": frames.max() ?? 0, "hitches": Double(frames.filter { $0 > 1000 / 60 }.count)]
                if memory > 0, peak > 0 { values["memoryMB"] = max(0, peak - memory) / 1024 }
                return values
            }
        }
        var result = policy.report(samples)
        result["scroll"] = scrolled
        result["switch"] = scenario.update.isEmpty ? "reopen" : "mock update"
        return result
    }
}

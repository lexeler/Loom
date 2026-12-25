@testable import LoomDesktop
@testable import LoomRenderer
import LoomCompiler
import LoomCore
import XCTest

final class SystemDisplayTests: XCTestCase {
    private var changed: (() -> Void)?
    private var reduces = false
    private let kept = (environment: GlassSetting.environment, renderer: GlassSetting.renderer, supported: GlassSetting.supported, isSoftware: GlassSetting.isSoftware)

    override func setUp() {
        GlassSetting.requested = .gpui
        GlassSetting.supported = { true }
        SystemDisplay.follow(reduceTransparency: { [unowned self] in reduces }) { [unowned self] action in
            changed = action
            return { [weak self] in self?.changed = nil }
        }
    }

    override func tearDown() {
        SystemDisplay.follow(reduceTransparency: { false }) { _ in {} }
        (GlassSetting.requested, GlassSetting.environment, GlassSetting.renderer) = (nil, kept.environment, kept.renderer)
        (GlassSetting.supported, GlassSetting.isSoftware) = (kept.supported, kept.isSoftware)
        SystemDisplay.followRenderer()
        LoomStandardLibrary.reduceMotionOverride = nil
    }

    private func change(_ value: Bool) {
        reduces = value
        changed?()
    }

    private func screen(_ source: String, state: [String: Value] = [:]) throws -> Screen {
        let screen = try Screen(document: LoomCompiler.compile(source), title: "", size: CGSize(width: 100, height: 60), state: state)
        screen.painter.glass.send = { _ in true }
        screen.frame(CGSize(width: 100, height: 60), scale: 1, time: 0)
        return screen
    }

    private func text(_ screen: Screen) -> String? {
        var found: String?
        screen.runtime.root.forEachDescendant { if $0.kind == .text { found = $0.style.text } }
        return found
    }

    func testGlassIsAFlatPanelWhileTheSystemReducesTransparency() throws {
        let screen = try screen("ZStack {}.frame(width: 60, height: 40).glass(radius: 10)")
        XCTAssertEqual(screen.painter.flatPanels, 0)
        change(true)
        XCTAssertEqual(GlassSetting.summary, "glass: flat, the system reduces transparency")
        screen.frame(CGSize(width: 100, height: 60), scale: 1, time: 1)
        XCTAssertEqual(screen.painter.flatPanels, 1)
        change(false)
        screen.frame(CGSize(width: 100, height: 60), scale: 1, time: 2)
        XCTAssertEqual(screen.painter.flatPanels, 0)
    }

    func testAnOpenScreenFollowsBothSettings() throws {
        let screen = try screen("VStack { Text((env.reduceMotion ? \"still\" : \"moving\") + (env.reduceTransparency ? \" opaque\" : \" clear\")) }")
        XCTAssertEqual(text(screen), "moving clear")
        LoomStandardLibrary.reduceMotionOverride = true
        change(true)
        screen.frame(CGSize(width: 100, height: 60), scale: 1, time: 1)
        XCTAssertEqual(text(screen), "still opaque")
        XCTAssertTrue(screen.reducesMotion)
    }

    private func draw(_ software: Bool, _ screen: Screen, at time: Double) {
        GlassSetting.isSoftware = { software }
        SystemDisplay.followRenderer()
        screen.frame(CGSize(width: 100, height: 60), scale: 1, time: time)
    }

    func testAWindowDrawnByTheProcessorHasSolidPanels() throws {
        (GlassSetting.requested, GlassSetting.environment, GlassSetting.renderer) = (nil, nil, nil)
        let screen = try screen("ZStack { Text(env.reduceTransparency ? \"opaque\" : \"clear\") }.frame(width: 60, height: 40).glass(radius: 10)")
        for (step, software) in [false, true, false, true].enumerated() {
            draw(software, screen, at: Double(step + 1))
            XCTAssertEqual(screen.painter.flatPanels, software ? 1 : 0)
            XCTAssertEqual(text(screen), software ? "opaque" : "clear")
            XCTAssertEqual(GlassSetting.summary, software ? "glass: flat, the processor draws the window" : "glass: gpui")
        }
    }

    func testAPanelOnTheProcessorLetsNothingThrough() throws {
        (GlassSetting.requested, GlassSetting.environment, GlassSetting.renderer) = (nil, nil, nil)
        for name in ["Day", "Night"] {
            let palette = try Palette(file: nil, name: name)
            for fields: [String: Value] in [[:], ["forceBlur": true], ["tint": "card", "tintAlpha": .double(0)], ["appearance": "dark"], ["look": "baked"]] {
                let backdrop = Value.record(LoomRecord(["material": "glass"].merging(fields) { $1 }))
                GlassSetting.isSoftware = { true }
                XCTAssertEqual(GlassPanel(backdrop, palette).fill.a, 1, "\(name) \(fields)")
                GlassSetting.isSoftware = { false }
                XCTAssertLessThan(GlassPanel(backdrop, palette).fill.a, 1, "\(name) \(fields)")
            }
        }
    }

    func testAnExplicitChoiceKeepsTheGlassOnTheProcessor() {
        GlassSetting.isSoftware = { true }
        for (requested, environment, renderer, reduces) in [
            (nil, nil, nil, true), (.gpui, nil, nil, false), (nil, .gpui, nil, false), (nil, nil, "wgpu", false),
            (nil, nil, "cpu", true), (.flat, .gpui, "wgpu", true), (nil, .flat, "wgpu", true), (.gpui, .flat, "cpu", false)
        ] as [(GlassBackend?, GlassBackend?, String?, Bool)] {
            (GlassSetting.requested, GlassSetting.environment, GlassSetting.renderer) = (requested, environment, renderer)
            XCTAssertEqual(GlassSetting.reducesTransparency, reduces, "\(String(describing: (requested, environment, renderer)))")
        }
        (GlassSetting.requested, GlassSetting.systemReducesTransparency) = (.gpui, true)
        XCTAssertEqual(GlassSetting.active, .flat)
    }

    func testAValueFromTheMockFileStays() throws {
        let screen = try screen("Text(env.reduceMotion ? \"still\" : \"moving\")", state: ["env.reduceMotion": .bool(true)])
        change(true)
        XCTAssertEqual(screen.runtime.value(of: "env.reduceMotion"), .bool(true))
    }
}

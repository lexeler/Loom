import Foundation
@testable import LoomTools
import XCTest

final class EditorLayoutPortableTests: XCTestCase {
    func testDefaultClampingAndPreferencesPersistInIsolatedSuite() throws {
        let suite = "LoomEditorLayoutPortableTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LoomEditorLayoutStore(defaults: defaults, prefix: "test.")
        XCTAssertEqual(store.sidebarWidth, 260)
        XCTAssertFalse(store.sidebarCollapsed)
        XCTAssertEqual(store.editorFraction, 0.48)
        XCTAssertEqual(store.bottomPanelHeight, 210)
        XCTAssertFalse(store.bottomPanelCollapsed)
        XCTAssertEqual(store.selectedBottomTab, "state")
        XCTAssertFalse(store.minimapVisible)
        XCTAssertEqual(store.previewPreset, .fit)
        XCTAssertEqual(store.previewZoom, 1.0)

        store.sidebarWidth = 100
        XCTAssertEqual(store.sidebarWidth, 228)
        store.sidebarWidth = 500
        XCTAssertEqual(store.sidebarWidth, 360)
        store.sidebarWidth = 300
        store.editorFraction = 0.05
        XCTAssertEqual(store.editorFraction, 0.24, accuracy: 0.0001)
        store.editorFraction = 0.95
        XCTAssertEqual(store.editorFraction, 0.76, accuracy: 0.0001)
        store.editorFraction = 0.55
        store.bottomPanelHeight = 40
        XCTAssertEqual(store.bottomPanelHeight, 120)
        store.bottomPanelHeight = 800
        XCTAssertEqual(store.bottomPanelHeight, 480)
        store.bottomPanelHeight = 250
        store.previewZoom = 0.1
        XCTAssertEqual(store.previewZoom, 0.5)
        store.previewZoom = 5
        XCTAssertEqual(store.previewZoom, 2)
        store.previewZoom = 1.25
        store.sidebarCollapsed = true
        store.bottomPanelCollapsed = true
        store.selectedBottomTab = "tree"
        store.minimapVisible = true
        store.previewPreset = .floatingPanel

        let reopened = LoomEditorLayoutStore(defaults: defaults, prefix: "test.")
        XCTAssertEqual(reopened.sidebarWidth, 300)
        XCTAssertEqual(reopened.editorFraction, 0.55, accuracy: 0.0001)
        XCTAssertEqual(reopened.bottomPanelHeight, 250)
        XCTAssertEqual(reopened.previewZoom, 1.25)
        XCTAssertTrue(reopened.sidebarCollapsed)
        XCTAssertTrue(reopened.bottomPanelCollapsed)
        XCTAssertEqual(reopened.selectedBottomTab, "tree")
        XCTAssertTrue(reopened.minimapVisible)
        XCTAssertEqual(reopened.previewPreset, .floatingPanel)
    }

    func testStoredInvalidValuesAndDistinctPrefixesStayIndependent() throws {
        let suite = "LoomEditorLayoutPortableTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = LoomEditorLayoutStore(defaults: defaults, prefix: "first.")
        let other = LoomEditorLayoutStore(defaults: defaults, prefix: "second.")
        store.sidebarWidth = 320
        store.previewPreset = .widgetLarge
        store.selectedBottomTab = "events"
        XCTAssertEqual(other.sidebarWidth, 260)
        XCTAssertEqual(other.previewPreset, .fit)
        XCTAssertEqual(other.selectedBottomTab, "state")
        defaults.set(-10.0, forKey: "first.sidebarWidth")
        defaults.set(800.0, forKey: "first.bottomPanelHeight")
        defaults.set(0.0, forKey: "first.previewZoom")
        defaults.set("invalidPreset", forKey: "first.previewPreset")
        XCTAssertEqual(store.sidebarWidth, 260)
        XCTAssertEqual(store.bottomPanelHeight, 480)
        XCTAssertEqual(store.previewZoom, 1)
        XCTAssertEqual(store.previewPreset, .fit)
    }

    func testAllPreviewPresetGeometryAndWindowConstants() {
        let expected: [(LoomPreviewDevicePreset, String, String, String, CGSize?, LoomPreviewFrameStyle)] = [
            (.fit, "Fit", "Fit", "arrow.up.left.and.arrow.down.right", nil, .none),
            (.compact320, "320 pt", "320", "rectangle.inset.filled", CGSize(width: 320, height: 0), .sheet),
            (.sheet380, "380 pt", "380", "rectangle.inset.filled", CGSize(width: 380, height: 0), .sheet),
            (.panel480, "480 pt", "480", "rectangle.inset.filled", CGSize(width: 480, height: 0), .sheet),
            (.wide640, "640 pt", "640", "rectangle.inset.filled", CGSize(width: 640, height: 0), .sheet),
            (.floatingPanel, "Floating Panel", "Panel", "macwindow", CGSize(width: 360, height: 480), .floatingPanel),
            (.sidePanel, "Side Panel", "Side", "sidebar.right", CGSize(width: 320, height: 560), .sidePanel),
            (.widgetCompact, "Widget Small", "Widget S", "square.grid.2x2", CGSize(width: 290, height: 156), .widget),
            (.widgetLarge, "Widget Large", "Widget L", "square.grid.2x2", CGSize(width: 290, height: 320), .widget),
        ]
        XCTAssertEqual(LoomPreviewDevicePreset.allCases, expected.map { $0.0 })
        for (preset, title, short, icon, size, frame) in expected {
            let rows = EditorBarAction.presets(preset)
            XCTAssertEqual(rows.filter(\.checked).map(\.action), [.preset(preset)])
            XCTAssertEqual(rows.filter { !$0.entry.separator }.map(\.action), expected.map { .preset($0.0) })
            XCTAssertEqual(preset.title, title)
            XCTAssertEqual(preset.shortTitle, short)
            XCTAssertEqual(preset.symbolName, icon)
            XCTAssertEqual(preset.size, size)
            XCTAssertEqual(preset.frameStyle, frame)
            XCTAssertEqual(LoomPreviewDevicePreset(rawValue: preset.rawValue), preset)
        }
        XCTAssertEqual(LoomEditorWindowStyle.headerHeight, 46)
        XCTAssertEqual(LoomEditorWindowStyle.trafficLightInset, 78)
    }
}

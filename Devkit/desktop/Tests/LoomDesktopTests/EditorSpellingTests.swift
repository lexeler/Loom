#if LOOM_PORTABLE
@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import LoomNavigation
import LoomSpelling
@testable import LoomUI
import XCTest

final class EditorSpellingTests: XCTestCase {
    private let size = CGSize(width: 400, height: 300)
    private var window: LoomViewWindow!
    private var stage: DesktopStage!
    private var view: LoomView!
    private var editor: LoomTypesetEditor!
    private var session: UInt32 = 0

    override func setUpWithError() throws {
        prepareDesktopText()
        DesktopStage.install()
        let words = try XCTUnwrap(LoomSpellingDictionary(affixes: Array("SET UTF-8\nTRY aehlorstw\nSFX S Y 1\nSFX S 0 s .\n".utf8), words: Array("3\nhello\nworld/S\nthe\n".utf8)))
        Desktop.installSpeller(LoomSpellingChecker { script, done in if script == .latin { done([words]) } })
        view = LoomView(document: try LoomCompiler.compile("Rect().fillWidth().fillHeight()"), frame: CGRect(x: 20, y: 60, width: 300, height: 200), trust: .app)
        window = LoomViewWindow(size: size)
        window.root.addSubview(view)
        stage = try DesktopStage(window, title: "Editor")
        stage.show()
        editor = LoomTypesetEditor()
        editor.caretBlinkInterval = 0
        editor.isContinuousSpellCheckingEnabled = true
        editor.attach(to: view)
        settle()
        for kind: UInt32 in 1...2 { mouse(kind, 60, 80, 0, 1, 0) }
        settle()
        session = Screen.nextSession() - 1
    }

    override func tearDown() {
        editor.detach()
        (Screen.speller, LoomTypesetEditor.speller) = (nil, nil)
        (Desktop.layers, Desktop.screen, Desktop.back, Desktop.stage) = ([], nil, nil, nil)
        LoomView.makeSurface = nil
        LoomHostMotion.now = { LoomHostClock.now }
        LoomHostMotion.onNeedsFrame = nil
        (window, stage, view, editor) = (nil, nil, nil, nil)
    }

    private func settle() {
        for _ in 0..<4 {
            _ = RunLoop.main.run(mode: .default, before: .distantPast)
            Desktop.ahead += 0.5
            frame(Float(size.width), Float(size.height), 1, LoomHostClock.now)
        }
    }

    private func type(_ text: String) {
        for letter in text { XCTAssertTrue(stage.takesText(0, session: session, range: nil, text: String(letter), selected: nil)) }
        settle()
    }

    private func click(_ index: Int, button: UInt32) {
        let caret = view.convert(editor.caretRect(at: index), to: nil)
        for kind: UInt32 in 1...2 { mouse(kind, Float(caret.midX), Float(caret.midY), button, 1, 0) }
        settle()
    }

    private var drawn: Int { stage.screen.runtime.value(of: "views")?.asList?.count ?? 0 }

    func testARightClickFindsTheMarkedWordUnderThePointer() throws {
        var found: LoomMisspelling?
        view.onHostSecondaryPointer = { [unowned self] _, point in
            editor.misspelling(at: point) { found = $0 }
            return true
        }
        type("hello wrold ")
        click(2, button: 1)
        XCTAssertNil(found)
        click(8, button: 1)
        let word = try XCTUnwrap(found)
        XCTAssertEqual(word.guesses.first, "world")
        editor.correct(word, with: "world")
        XCTAssertEqual(editor.string, "hello world ")
        XCTAssertNil(editor.spellingMark(at: 8))
    }

    func testAHostedEditorSharesTheCheckerOfTheFields() {
        type("wrold teh ")
        XCTAssertEqual([0, 6].map { editor.spellingMark(at: $0) }, [.spelling, .spelling])
        Screen.speller?.ignore("wrold")
        XCTAssertEqual([0, 6].map { editor.spellingMark(at: $0) }, [nil, .spelling])
    }

    func testTheDotsAreDrawnButAreNotInThePictureOfTheText() throws {
        type("hello wrold ")
        func red(_ image: LoomPixelImage?) throws -> [CGPoint] {
            let image = try XCTUnwrap(image), pixels = image.pixels
            return (0..<image.width * image.height).compactMap { pixel in
                let x = pixel % image.width, y = pixel / image.width, start = y * image.bytesPerRow + x * 4
                return pixels[start + 2] > 200 && pixels[start + 1] < 100 ? CGPoint(x: x, y: y) : nil
            }
        }
        let word = try XCTUnwrap(editor.rect(for: NSRange(location: 6, length: 5))).rect, shown = try red(view.capture(scale: 1))
        XCTAssertGreaterThan(shown.count, 8)
        XCTAssertTrue(shown.allSatisfy { word.contains($0) && $0.y > word.midY }, "\(shown) \(word)")
        XCTAssertEqual(try red(editor.picture(in: view.bounds, scale: 1)), [])
        settle()
        XCTAssertEqual(try red(view.capture(scale: 1)), shown)
    }

    func testAHundredMarkedWordsAreDrawnAsOneLayer() {
        editor.isContinuousSpellCheckingEnabled = false
        editor.paste(String(repeating: "wrold ", count: 100))
        settle()
        let plain = drawn
        editor.isContinuousSpellCheckingEnabled = true
        settle()
        XCTAssertEqual(drawn, plain + 1)
    }
}
#endif

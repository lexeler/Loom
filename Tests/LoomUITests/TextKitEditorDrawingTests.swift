import AppKit
import LoomCore
@testable import LoomUI
import XCTest

final class TextKitEditorDrawingTests: XCTestCase {
    private final class CalibratedTextView: NSTextView {
        var origin = CGPoint(x: 0, y: 5)
        override var textContainerOrigin: NSPoint { origin }
        override func draw(_ dirtyRect: NSRect) {
            if let context = NSGraphicsContext.current?.cgContext {
                let smooth = (window?.backingScaleFactor ?? 1) == 1
                context.setAllowsFontSubpixelPositioning(true)
                context.setShouldSubpixelPositionFonts(true)
                context.setAllowsAntialiasing(true)
                context.setShouldAntialias(true)
                context.setAllowsFontSmoothing(smooth)
                context.setShouldSmoothFonts(smooth)
            }
            super.draw(dirtyRect)
        }
    }

    private let size = CGSize(width: 260, height: 90)
    private let text: NSAttributedString = {
        let font = NSFont.systemFont(ofSize: 13)
        return NSAttributedString(string: "Hello, world! The quick brown fox jumps over the lazy dog. Привет 123\nשלום עולם and مرحبا", attributes: [.font: font, .foregroundColor: NSColor.black])
    }()

    private func bitmap(of view: NSView) throws -> NSBitmapImageRep {
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep
    }

    private func differingPixels(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> (count: Int, inked: Int) {
        var count = 0
        var inked = 0
        for y in 0..<min(a.pixelsHigh, b.pixelsHigh) {
            for x in 0..<min(a.pixelsWide, b.pixelsWide) {
                guard let left = a.colorAt(x: x, y: y), let right = b.colorAt(x: x, y: y) else { continue }
                if left.alphaComponent > 0.05 || right.alphaComponent > 0.05 { inked += 1 }
                if abs(left.alphaComponent - right.alphaComponent) > 0.02 || abs(left.redComponent * left.alphaComponent - right.redComponent * right.alphaComponent) > 0.02 { count += 1 }
            }
        }
        return (count, inked)
    }

    func testCalibratedGlyphsDrawWhereTheComposerTextViewDrawsThem() throws {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: CGSize(width: size.width * 2, height: size.height)), styleMask: [.borderless], backing: .buffered, defer: false)
        let reference = CalibratedTextView(frame: NSRect(origin: .zero, size: size))
        reference.drawsBackground = false
        reference.isRichText = false
        reference.textContainerInset = .zero
        reference.textStorage?.setAttributedString(text)
        window.contentView?.addSubview(reference)

        let container = NSTextContainer(size: CGSize(width: size.width, height: 100_000))
        let view = LoomView(document: Document(nodes: [Node(kind: .spacer)]), trust: .app, usesContextInk: true)
        view.frame = NSRect(origin: CGPoint(x: size.width, y: 0), size: size)
        window.contentView?.addSubview(view)
        let editor = LoomTextKitEditor(attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black], textContainer: container)
        editor.caretBlinkInterval = 0
        editor.textInset = CGSize(width: 0, height: 5)
        editor.usesCalibratedTextDrawing = true
        editor.attach(to: view)
        editor.setAttributedText(text)

        XCTAssertEqual(container.lineFragmentPadding, reference.textContainer?.lineFragmentPadding)
        let glyphs = editor.layoutManager.numberOfGlyphs
        for glyph in stride(from: 0, to: glyphs, by: 7) {
            let ours = editor.layoutManager.location(forGlyphAt: glyph)
            let theirs = try XCTUnwrap(reference.layoutManager).location(forGlyphAt: glyph)
            XCTAssertEqual(ours.x, theirs.x, accuracy: 0.01)
            let ourLine = editor.layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            let theirLine = try XCTUnwrap(reference.layoutManager).lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            XCTAssertEqual(ourLine, theirLine)
        }

        let ours = try bitmap(of: view)
        let theirs = try bitmap(of: reference)
        let difference = differingPixels(ours, theirs)
        XCTAssertGreaterThan(difference.inked, 500)
        XCTAssertEqual(difference.count, 0, "\(difference.count) of \(difference.inked) inked pixels differ")

        editor.usesCalibratedTextDrawing = false
        reference.origin = CGPoint(x: 0, y: 5)
        XCTAssertGreaterThan(try bitmap(of: view).size.width, 0)
    }

    func testLetterSmoothingFollowsTheScaleOfTheScreenAndNotOfTheViewsOwnCoordinates() throws {
        final class Probe: NSView {
            var smooths: Bool?
            override func draw(_ dirtyRect: NSRect) { smooths = NSGraphicsContext.current?.cgContext.smoothsFontsAtItsScale }
        }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: true)
        let probe = Probe(frame: NSRect(origin: .zero, size: size))
        window.contentView?.wantsLayer = true
        probe.wantsLayer = true
        window.contentView?.addSubview(probe)
        probe.layer?.setNeedsDisplay()
        probe.layer?.displayIfNeeded()
        XCTAssertEqual(try XCTUnwrap(probe.smooths), window.backingScaleFactor <= 1)

        for scale in [CGFloat(1), 2] {
            let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.scaleBy(x: scale, y: -scale)
            XCTAssertEqual(context.smoothsFontsAtItsScale, scale == 1)
        }
    }

    func testTheBackgroundColourIsMirroredInTheLayer() {
        let view = LoomView(document: Document(nodes: [Node(kind: .spacer)]), trust: .app, usesContextInk: true)
        view.wantsLayer = true
        let editor = LoomTextKitEditor()
        editor.backgroundColor = NSColor.red.withAlphaComponent(0.01)
        editor.attach(to: view)
        XCTAssertEqual(view.layer?.backgroundColor, NSColor.red.withAlphaComponent(0.01).cgColor)
        editor.backgroundColor = nil
        XCTAssertNil(view.layer?.backgroundColor)
        editor.backgroundColor = .blue
        editor.detach()
        XCTAssertNil(view.layer?.backgroundColor)
    }
}

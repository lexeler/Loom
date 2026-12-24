#if LOOM_CAPTURE && (os(Linux) || os(Windows))
import CLoomHost
import Foundation
import LoomCompiler
import LoomCore
@_spi(LoomDesktop) import LoomTools
import LoomUI

enum PreviewSheet {
    private struct Tile {
        let picture: URL
        let pixels: PreviewSheetLayout.Pixels
        let caption: String
        let rows: [[String: Any]]
    }

    private final class Shot {
        let prepare: () throws -> Void
        let draw: () -> Void
        var problem: Error?

        init(prepare: @escaping () throws -> Void, draw: @escaping () -> Void) {
            (self.prepare, self.draw) = (prepare, draw)
        }
    }

    private static let settling = 10.0
    private static let labels = """
    state labels = []
    ZStack(alignment: .topLeading) {
        for label in labels {
            Text(label.text).font(12, weight: .medium).foreground("#ffffff").lineLimit(1).frame(width: label.width, height: label.height, alignment: .leading).offset(x: label.x, y: label.y)
        }
    }.fillWidth().fillHeight().background("#242424")
    """
    private static var current: Shot?

    static func save(_ screen: URL, variants: String, to output: URL, options: Options) throws -> [String: Any] {
        guard let list = try JSONSerialization.jsonObject(with: Data(variants.utf8)) as? [[String: Any]] else { throw Failure("--previews needs a JSON list of variants") }
        let prelude = try Prelude.cached(options.prelude)
        let registry = try LoomPortableCheck.fixtureRegistry(for: screen, base: prelude.libraries)
        let candidates = try LoomPreviewSheet.candidates(list, source: String(contentsOf: screen, encoding: .utf8), scenarios: LoomScenarioFile.load(beside: screen), skins: []) {
            try LoomPortableAST.apply($0, to: $1)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var documents: [String: Document] = [:], tiles: [Tile] = []
        for (index, candidate) in candidates.enumerated() {
            do {
                let document = try documents[candidate.source] ?? Screen.compile(screen, prelude: prelude, source: candidate.source, registry: registry)
                documents[candidate.source] = document
                tiles.append(try tile(candidate, document, registry: registry, options: options, to: folder.appendingPathComponent("\(index).png"), after: tiles.map(\.pixels)))
            } catch {
                throw Failure("variant \(index + 1), \(candidate.label): \(error)")
            }
        }
        guard let first = tiles.first, let layout = PreviewSheetLayout(tiles.map(\.pixels)) else { throw Failure("--previews needs a variant") }
        try draw(tiles, layout, to: output)
        let reports = tiles.enumerated().map { index, tile -> [String: Any] in
            ["label": tile.caption, "changes": index == 0 ? [] : LoomElementDiff.compare(first.rows, tile.rows, limit: 25)]
        }
        return ["variants": reports, "width": layout.width, "height": layout.height, "png": output.path]
    }

    private static func tile(_ candidate: LoomPreviewSheet.Candidate, _ document: Document, registry: LoomLibraries, options: Options, to file: URL, after tiles: [PreviewSheetLayout.Pixels]) throws -> Tile {
        let size = try LoomTestState(candidate.scenario, for: document, registry: registry).size(for: document)
        guard PreviewSheetLayout.fits(size, scale: candidate.scale, after: tiles) else { throw Failure("the pictures of the sheet exceed 16 megapixels") }
        var options = options
        options.scale = max(1, candidate.scale)
        let scale = options.scale
        var session: DesktopTestScreen?, rows: [[String: Any]] = []
        func show() {
            guard let session else { return }
            session.screen.frame(size, scale: scale, time: session.test.seconds + settling)
        }
        try capture(to: file, size: size, scale: scale, Shot(prepare: {
            let opened = try DesktopTestScreen(document, registry: registry, scenario: candidate.scenario, options: options, recordCalls: false)
            try opened.playScenario()
            session = opened
            show()
            rows = opened.screen.elementInspector().inspectionOfEverything()
            loom_host_cut(0, 0, UInt32(max(1, size.width * scale)), UInt32(max(1, size.height * scale)))
        }, draw: show))
        let pixels = PreviewSheetLayout.Pixels(width: max(1, Int(size.width * candidate.scale)), height: max(1, Int(size.height * candidate.scale)))
        return Tile(picture: file, pixels: pixels, caption: candidate.caption(size), rows: rows)
    }

    private static func draw(_ tiles: [Tile], _ layout: PreviewSheetLayout, to output: URL) throws {
        let size = CGSize(width: layout.width, height: layout.height)
        func flipped(_ frame: CGRect) -> CGRect { CGRect(x: frame.minX, y: size.height - frame.maxY, width: frame.width, height: frame.height) }
        let captions = tiles.enumerated().map { index, tile -> Value in
            let frame = flipped(layout.label(index))
            return ["text": .string(tile.caption), "x": .double(frame.minX), "y": .double(frame.minY), "width": .double(frame.width), "height": .double(frame.height)]
        }
        let sheet = try Screen(document: LoomCompiler.compile(labels), title: "", size: size, state: ["labels": .list(captions)])
        let pictures = tiles.enumerated().map { (id: loom_image_open($1.picture.path), frame: flipped(layout.picture($0))) }
        defer { pictures.forEach { loom_image_close($0.id) } }
        try capture(to: output, size: size, scale: 1, Shot(prepare: {}, draw: {
            sheet.frame(size, scale: 1, time: 0)
            for (id, frame) in pictures {
                let (x, y, width, height) = (Float(frame.minX), Float(frame.minY), Float(frame.width), Float(frame.height))
                _ = loom_image_paint(id, 0, x, y, width, height, x, y, width, height, 0, 0, 0, 0, 0, 1)
            }
        }))
    }

    private static func capture(to file: URL, size: CGSize, scale: Double, _ shot: Shot) throws {
        guard current == nil else { throw Failure("a sheet is already being drawn") }
        let wasCapturing = GlassHost.capturing, wereInstant = PressFades.areInstant
        (current, GlassHost.capturing, PressFades.areInstant) = (shot, true, true)
        defer { (current, GlassHost.capturing, PressFades.areInstant) = (nil, wasCapturing, wereInstant) }
        let captured = loom_host_capture(file.path, Float(size.width), Float(size.height), Float(scale), { _, _, _, _ in PreviewSheet.current?.draw() }, { _, _, _, _, _, _ in },
                                         { _, _, _, _, _ in }, { _, _, _ in }, { index in
            guard index == 0, let shot = PreviewSheet.current else { return false }
            do { try shot.prepare() } catch { shot.problem = error }
            return shot.problem == nil
        })
        if let problem = shot.problem { throw problem }
        guard captured else { throw Failure("could not draw \(file.lastPathComponent)") }
    }
}
#endif

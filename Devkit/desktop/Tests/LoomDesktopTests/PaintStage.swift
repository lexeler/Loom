@testable import LoomDesktop
import CLoomHost
import LoomCompiler
import LoomCore
import XCTest

final class PaintStage {
    private static var shown: (stage: PaintStage, times: [Double])?

    let session: LoomLayoutSession
    let painter: Painter
    let size: CGSize
    var before: ((Double) -> Void)?

    init(_ source: String, _ size: CGSize = CGSize(width: 200, height: 160), theme: String = "Day") throws {
        let images = try Images(icons: nil, media: nil), type = Typesetter(palette: try Palette(file: nil, name: theme), images: images)
        session = LoomLayoutSession(document: try LoomCompiler.compile(source), measurer: type)
        painter = Painter(type: type, images: images, document: session.runtime.document)
        painter.isActive = { true }
        self.size = size
    }

    func frame(_ time: Double) -> Double? {
        before?(time)
        painter.time = time
        return painter.paint(session.layout(in: size), size: size, background: painter.palette.ink(.token("background"), "background"))
    }

    func shot(_ times: Double...) throws -> Data { try shot(times) }

    func shot(_ times: [Double]) throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        Self.shown = (self, times.isEmpty ? [0] : times)
        defer {
            Self.shown = nil
            try? FileManager.default.removeItem(at: file)
        }
        XCTAssertTrue(loom_host_capture(file.path, Float(size.width), Float(size.height), 1, { _, _, _, _ in
            guard let shown = PaintStage.shown else { return }
            shown.times.forEach { _ = shown.stage.frame($0) }
            PaintStage.shown?.times.removeFirst(shown.times.count - 1)
        }, { _, _, _, _, _, _ in }, { _, _, _, _, _ in }, { _, _, _ in }, { _ in false }))
        return try Data(contentsOf: file)
    }
}

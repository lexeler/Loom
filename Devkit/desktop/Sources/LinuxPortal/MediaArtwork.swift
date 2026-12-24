import Foundation
import Glibc
import PlatformServices

final class MediaArtwork {
    private struct Entry {
        let image: PlatformImage
        let file: URL
    }

    private static let maximumInputSide = 4096
    private static let maximumInputPixels = 4 * 1024 * 1024
    private static let maximumOutputSide = 512

    private let temporaryDirectory: URL
    private var directory: URL?
    private var current: Entry?

    init(temporaryDirectory: URL = FileManager.default.temporaryDirectory) {
        self.temporaryDirectory = temporaryDirectory
    }

    deinit { clear() }

    func publish(_ image: PlatformImage?, using publishURI: (String) -> Void) {
        let previous = current
        if let previous, image == previous.image {
            publishURI(previous.file.absoluteString)
            return
        }

        current = image.flatMap(write)
        publishURI(current?.file.absoluteString ?? "")
        if let previous { _ = unlink(previous.file.path) }
        if current == nil { removeDirectory() }
    }

    func clear() {
        if let current { _ = unlink(current.file.path) }
        current = nil
        removeDirectory()
    }

    private func write(_ image: PlatformImage) -> Entry? {
        guard let png = Self.png(image), let directory = makeDirectory() else { return nil }
        let file = directory.appendingPathComponent(UUID().uuidString + ".png")
        guard (try? png.write(to: file, options: .atomic)) != nil else { return nil }
        return Entry(image: image, file: file)
    }

    private func makeDirectory() -> URL? {
        if let directory { return directory }
        let folder = temporaryDirectory.appendingPathComponent("loom-mpris-\(UUID().uuidString)", isDirectory: true)
        guard mkdir(folder.path, 0o700) == 0 else { return nil }
        directory = folder
        return folder
    }

    private func removeDirectory() {
        guard let directory else { return }
        if rmdir(directory.path) == 0 || errno == ENOENT { self.directory = nil }
    }

    private static func png(_ image: PlatformImage) -> Data? {
        let width = image.width, height = image.height
        let side = max(width, height)
        guard width > 0, height > 0, side <= maximumInputSide, width <= maximumInputPixels / height,
              let pixels = image.pixels, pixels.premultipliedRGBA.count == width * height * 4 else { return nil }

        if side <= maximumOutputSide { return PlatformPNG.encode(width: width, height: height, pixels: pixels) }

        let targetWidth = max(1, (width * maximumOutputSide + side / 2) / side)
        let targetHeight = max(1, (height * maximumOutputSide + side / 2) / side)
        guard let validated = PlatformImage(width: width, height: height, pixels: pixels),
              let resized = validated.pixels(width: targetWidth, height: targetHeight) else { return nil }
        return PlatformPNG.encode(width: targetWidth, height: targetHeight, pixels: resized)
    }
}

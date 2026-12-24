# os: windows-latest macos-latest
# commit: d957bc4992ba9288bd5a434785dfc463c67aa92f
set -eo pipefail
if [[ "$RUNNER_OS" == Windows ]]; then
  export MSYS2_ARG_CONV_EXCL=/STACK:
  swift test -Xlinker /STACK:8388608 --filter 'Loom3DPortableTests' 2>&1 | grep -E "error|failed|Executed|Build" | tail -40
  exit 0
fi
sudo xcode-select --switch /Applications/Xcode_26.2.app || true
flags=(-Xswiftc -Xfrontend -Xswiftc -disable-round-trip-debug-types)
mkdir -p star
for name in premium_star.glb premium_coin.glb texture.jpg lighterTexture.jpg darkerTexture.jpg premium_gold.png diagonal_shine.png particles.png badgestar.png coin_anim.png; do
  curl -fsSL -o star/$name https://raw.githubusercontent.com/TelegramMessenger/telegram-macos/loom/Resources/premium/$name
done
curl -fsSL https://raw.githubusercontent.com/TelegramMessenger/telegram-macos/loom/packages/SceneEffects/Sources/Loom/scene.premium.star.loom | sed 's/paused: env.reduceMotion/paused: true/' > star/star.loom
cat > star/sphere.loom <<'LOOM'
Scene3D(camera: .perspective(fov: 40, position: [0, 0, 6]), linear: true) {
    Light(.ambient, intensity: 0.5)
    Light(.directional, intensity: 0.8, direction: [0.5, -0.6, -1])
    Mesh(.sphere).size(2).material(.gloss("#8a6cff", emissive: ["asset": "shine.png", "offset": [-0.4, 0]], emission: 0.2, roughness: 0.3, clearcoat: 0.7, fill: 0.5))
}.frame(width: 200, height: 200)
LOOM
cat > Tests/Loom3DTests/PictureOfTheStar.swift <<'SWIFT'
import AppKit
import XCTest
@testable import Loom3D
import LoomCompiler
import LoomCore
import LoomGLTF
import LoomUI

final class PictureOfTheStar: XCTestCase {
    private let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("star")

    private func image(_ name: String) -> CGImage? {
        let file = name == "shine.png" ? "diagonal_shine.png" : name.replacingOccurrences(of: "resource:", with: "")
        return NSImage(contentsOf: folder.appendingPathComponent(file)).flatMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
    }

    private func bgra(_ image: CGImage) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        CGContext(data: &bytes, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)!
            .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return bytes
    }

    private func publish(_ name: String, _ rgba: [UInt8], _ width: Int, _ height: Int) throws {
        let provider = try XCTUnwrap(CGDataProvider(data: Data(rgba) as CFData))
        let picture = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let text = try XCTUnwrap(NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])).base64EncodedString()
        var rest = Substring(text), part = 0
        while !rest.isEmpty {
            print("PNGPART \(name) \(part) \(rest.prefix(3000))")
            rest = rest.dropFirst(3000)
            part += 1
        }
    }

    private func draw(_ name: String, _ file: String, _ state: [String: Value], _ width: Int, _ height: Int) throws {
        var theme = LoomTheme.light
        theme.images = { self.image($0) }
        let document = try LoomCompiler.compile(String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8))
        let view = LoomView(document: document, theme: theme, frame: NSRect(x: 0, y: 0, width: width, height: height), trust: .app)
        let window = SnapshotWindow(hosting: view)
        defer { window.close() }
        for (key, value) in state { view.runtime.set(key, value) }
        view.startSources()
        view.updateNow()
        let plugin = try XCTUnwrap(view.plugin(LoomScenePlugin.self)), renderer = try XCTUnwrap(plugin.renderer)
        plugin.render(dt: 0)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: renderer.pixelFormat, width: width * 2, height: height * 2, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let texture = try XCTUnwrap(renderer.metal.device.makeTexture(descriptor: descriptor))
        let deadline = Date().addingTimeInterval(20)
        repeat {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            plugin.render(dt: 0, snapshot: texture)
        } while renderer.texturesPending && Date() < deadline
        var bytes = [UInt8](repeating: 0, count: width * height * 16)
        texture.getBytes(&bytes, bytesPerRow: width * 8, from: MTLRegionMake2D(0, 0, width * 2, height * 2), mipmapLevel: 0)
        for i in stride(from: 0, to: bytes.count, by: 4) { bytes.swapAt(i, i + 2) }

        var scene = view.runtime.root
        view.runtime.root.forEachDescendant { if $0.kind == .scene3D { scene = $0 } }
        let driver = SceneDriver3D(trust: .app)
        driver.scene.time = plugin.scene.time
        driver.sync(scene)
        XCTAssertTrue(driver.draw(width: width * 2, height: height * 2) { name in
            self.image(name).flatMap { SceneSprite3D(width: $0.width, height: $0.height, bgra: self.bgra($0)) }
        })
        let differences = bytes.indices.map { abs(Int(bytes[$0]) - Int(driver.pixels[$0])) }, drawn = stride(from: 3, to: bytes.count, by: 4).count { bytes[$0] > 0 }
        print("COMPARED \(name) device \(renderer.metal.device.name) pixels \(drawn) mean \(Double(differences.reduce(0, +)) / Double(max(1, drawn * 4))) max \(differences.max() ?? 0) over2 \(differences.count { $0 > 2 }) over8 \(differences.count { $0 > 8 }) time \(plugin.scene.time)")
        try publish(name + "-metal", bytes, width * 2, height * 2)
        try publish(name + "-cpu", driver.pixels, width * 2, height * 2)
    }

    func testPictures() throws {
        Loom3D.install()
        for name in ["premium_star.glb", "premium_coin.glb"] {
            ModelLibrary.register(name: name, payload: try GLTFImporter.payload(from: Data(contentsOf: folder.appendingPathComponent(name))))
        }
        let still: Value = .record(LoomRecord(["mode": .string("still"), "from": .list([.int(0), .int(1), .int(0)]), "to": .int(0), "speed": .int(0), "span": .int(0)]))
        let star: [String: Value] = ["width": .int(340), "height": .int(220), "shown": .bool(true), "motion": still]
        try draw("sphere", "sphere.loom", [:], 200, 200)
        try draw("premiumStar", "star.loom", star, 340, 220)
        for look in ["goldenStar", "businessCoin"] {
            try draw(look, "star.loom", star.merging(["look": .string(look)]) { $1 }, 340, 220)
        }
    }
}
SWIFT
swift build --build-tests "${flags[@]}" > build.log 2>&1 || { grep -E "error:" build.log | sort -u | head -40; exit 1; }
status=0
swift test --skip-build "${flags[@]}" --filter 'Loom3DTests.LinearScene3DTests|Loom3DTests.PictureOfTheStar|Loom3DPortableTests' > test.log 2>&1 || status=$?
grep -E "error:|failed|Executed|COMPARED|PNGPART|skipped" test.log | cut -c1-3300
exit $status

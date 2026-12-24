import Foundation
import Loom3D
import LoomCompiler
import LoomCore
import LoomGLTF

final class Letters: TextMeasurer {
    func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize { CGSize(width: 40, height: 16) }
    func imageSize(_ element: Element) -> CGSize { CGSize(width: 40, height: 16) }
}
func ms() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }
func rss() -> String { (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8))?.split(separator: "\n").first { $0.hasPrefix("VmHWM") }.map(String.init) ?? "" }
let args = CommandLine.arguments
let name = args[1], frames = Int(args[2])!, width = Int(args[3])!, height = Int(args[4])!, copies = Int(args[5])!
let raw = try Data(contentsOf: URL(fileURLWithPath: "/src/modelbench/models/\(name).glb"))
var t = ms()
@inline(never) func stageImport() throws -> Data { try GLTFImporter.payload(from: raw, options: .plugin).encoded() }
@inline(never) func stageAsset(_ d: Data) -> Model3DAsset { ModelLibrary.registerPayload(name: "m", data: d); return ModelLibrary.asset(named: "m", trust: .app)! }
let data = try stageImport()
let importMs = ms() - t; t = ms()
let asset = stageAsset(data)
let assetMs = ms() - t
let size = asset.boundsMax - asset.boundsMin, mid = (asset.boundsMax + asset.boundsMin) * 0.5
let reach = max(size.x, max(size.y, size.z)), k = 4 / reach
let clip = asset.clips.first.map { ".play(\"\($0.name)\")" } ?? ""
let source = """
Scene3D(camera: .perspective(fov: 46, position: [0, 3, \(copies > 1 ? 11 : 6)], target: [0, 1, 0]), background: "#a8dcff") {
    Light(.ambient, intensity: 0.4)
    Light(.directional, intensity: 0.8, direction: [-0.4, -1, -0.5])
    Mesh(.plane).size([40, 1, 40]).color("#7bc96f")
    for i in range(\(copies)) key i { Model("m").scale(\(k)).position([(i % 5) * 2.5 - \(copies > 1 ? "5" : "0"), \(Float(2) - 0 * mid.y), -floor(i / 5) * 3])\(clip) }
}.frame(width: 800, height: 600)
"""
let runtime = LoomRuntime(document: try LoomCompiler.compile(source), trust: .app)
_ = runtime.flush()
var container: Element? = runtime.root.kind == .scene3D ? runtime.root : nil
runtime.root.forEachDescendant { if $0.kind == .scene3D, container == nil { container = $0 } }
guard let container else { fatalError("no scene") }
LayoutEngine(measurer: Letters()).layout(runtime.root, in: CGSize(width: 800, height: 700))
let driver = SceneDriver3D(trust: .app)
driver.sync(container)
var times: [Double] = [], hash: UInt64 = 0xcbf2_9ce4_8422_2325
for i in 0..<frames {
    driver.advance(1 / 60)
    t = ms()
    guard driver.draw(width: width, height: height) || i > 0 && clip.isEmpty else { fatalError("frame \(i) not drawn") }
    times.append(ms() - t)
    if ProcessInfo.processInfo.environment["HASH"] != nil { for byte in driver.pixels { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 } }
}
if let out = ProcessInfo.processInfo.environment["PPM"] {
    var d = Data("P6\n\(width) \(height)\n255\n".utf8)
    let p = driver.pixels
    for i in stride(from: 0, to: p.count, by: 4) { d.append(contentsOf: p[i..<i + 3]) }
    try d.write(to: URL(fileURLWithPath: out))
}
let first = times.first ?? 0
times.sort()
print(name, "tris", asset.totalTriangles, "import", importMs, "asset", assetMs, "first", first, "median", times.isEmpty ? 0 : times[times.count / 2], "min", times.first ?? 0, "hash", String(hash, radix: 16), "buffers", driver.bufferBytes, rss())

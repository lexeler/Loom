import Foundation
import LoomGLTF
import LoomModelPayload
let args = CommandLine.arguments
let raw = try Data(contentsOf: URL(fileURLWithPath: args[1])), rounds = Int(args[2])!, wide = args.count > 3
let options: GLTFImportOptions = wide ? .standard : .plugin
var times: [Double] = [], out = Data()
@inline(never) func stage() throws -> ModelPreviewPayload { try GLTFImporter.payload(from: raw, options: options) }
for _ in 0..<rounds {
    let t = DispatchTime.now().uptimeNanoseconds
    let payload = try stage()
    times.append(Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6)
    if out.isEmpty { out = payload.encoded() }
}
var hash: UInt64 = 0xcbf2_9ce4_8422_2325
for b in out { hash = (hash ^ UInt64(b)) &* 0x100_0000_01b3 }
times.sort()
let peak = (try? String(contentsOfFile: "/proc/self/status", encoding: .utf8))?.split(separator: "\n").first { $0.hasPrefix("VmHWM") } ?? ""
print(args[1].split(separator: "/").last!, wide ? 1024 : 512, "median", times[times.count / 2], "min", times[0], "bytes", out.count, "hash", String(hash, radix: 16), peak)

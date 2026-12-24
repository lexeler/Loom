import Foundation
import ImageIO
import Metal
import UniformTypeIdentifiers

let folder = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
let allowed = 2

struct Failure: Error, CustomStringConvertible { let description: String }

func read(_ name: String) throws -> Data { try Data(contentsOf: folder.appendingPathComponent(name)) }
func text(_ name: String) throws -> String { String(decoding: try read(name), as: UTF8.self) }

guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { fatalError("no Metal device") }
let header = try text("loom/LoomShaderHeader.metal"), blurSource = try text("loom/blur.metal")
let base = try device.makeLibrary(source: header + "\n" + blurSource, options: nil)
let vertex = base.makeFunction(name: "loom_shader_vertex")!

func pipeline(_ fragment: MTLFunction) throws -> MTLRenderPipelineState {
    let d = MTLRenderPipelineDescriptor()
    d.vertexFunction = vertex
    d.fragmentFunction = fragment
    d.colorAttachments[0].pixelFormat = .bgra8Unorm
    return try device.makeRenderPipelineState(descriptor: d)
}

let blurPipeline = try pipeline(base.makeFunction(name: "loom_pass_blur")!)
var pipelines: [String: MTLRenderPipelineState] = [:]

func shader(_ name: String) throws -> MTLRenderPipelineState {
    if let known = pipelines[name] { return known }
    let library = try device.makeLibrary(source: header + "\n" + text("cases/\(name).txt"), options: nil)
    guard let function = library.makeFunction(name: name) else { throw Failure(description: "no function \(name)") }
    let made = try pipeline(function)
    pipelines[name] = made
    return made
}

func texture(_ width: Int, _ height: Int, _ format: MTLPixelFormat = .bgra8Unorm, _ data: Data? = nil) -> MTLTexture {
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
    d.usage = [.shaderRead, .renderTarget]
    d.storageMode = .shared
    let made = device.makeTexture(descriptor: d)!
    if let data { data.withUnsafeBytes { made.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: width * 4) } }
    return made
}

func bytes(_ t: MTLTexture) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: t.width * t.height * 4)
    t.getBytes(&out, bytesPerRow: t.width * 4, from: MTLRegionMake2D(0, 0, t.width, t.height), mipmapLevel: 0)
    return out
}

func sampler(_ wrap: Int, _ linear: Bool) -> MTLSamplerState {
    let d = MTLSamplerDescriptor(), modes: [MTLSamplerAddressMode] = [.clampToEdge, .repeat, .mirrorRepeat, .clampToZero]
    d.sAddressMode = modes[wrap]
    d.tAddressMode = modes[wrap]
    d.minFilter = linear ? .linear : .nearest
    d.magFilter = d.minFilter
    return device.makeSamplerState(descriptor: d)!
}

let clear = texture(1, 1, .bgra8Unorm, Data(repeating: 0, count: 4)), plain = sampler(0, true)
let files = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("cases").path)

func input(_ id: Int) throws -> MTLTexture {
    guard let file = files.first(where: { $0.hasPrefix("texture-\(id)-") }) else { return clear }
    let sides = file.dropFirst("texture-\(id)-".count).split(separator: ".")[0].split(separator: "x").compactMap { Int($0) }
    return texture(sides[0], sides[1], file.hasSuffix("r32") ? .r32Float : .bgra8Unorm, try read("cases/" + file))
}

func draw(_ state: MTLRenderPipelineState, into target: MTLTexture, _ uniforms: [Float], blur: [Float]? = nil, content: MTLTexture? = nil, inputs: [(MTLTexture, MTLSamplerState)] = []) throws {
    let pass = MTLRenderPassDescriptor(), buffer = queue.makeCommandBuffer()!
    pass.colorAttachments[0].texture = target
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
    pass.colorAttachments[0].storeAction = .store
    let encoder = buffer.makeRenderCommandEncoder(descriptor: pass)!
    encoder.setRenderPipelineState(state)
    encoder.setFragmentBytes(uniforms, length: uniforms.count * 4, index: 0)
    if let blur { encoder.setFragmentBytes(blur, length: blur.count * 4, index: 1) }
    encoder.setFragmentTexture(content ?? clear, index: 0)
    for i in 0..<2 {
        encoder.setFragmentTexture(i < inputs.count ? inputs[i].0 : clear, index: 1 + i)
        encoder.setFragmentSamplerState(i < inputs.count ? inputs[i].1 : plain, index: i)
    }
    encoder.setFragmentTexture(clear, index: 3)
    encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    encoder.endEncoding()
    buffer.commit()
    buffer.waitUntilCompleted()
    if let error = buffer.error { throw error }
}

func taps(_ sigma: Float) -> [Float] {
    guard sigma.isFinite, sigma > 0.01 else { return [0, 1] }
    let reach = Int(min(126, max(1, (sigma * 3).rounded(.up))))
    var weights: [Float] = [], total: Float = 0
    for k in 0...reach {
        weights.append(Float(exp(-Double(k * k) / Double(2 * sigma * sigma))))
        total += k == 0 ? weights[k] : 2 * weights[k]
    }
    var out: [Float] = [0, weights[0] / total], k = 1
    while k <= reach {
        let a = weights[k], b = k + 1 <= reach ? weights[k + 1] : 0
        if a + b == 0 { break }
        out += [(Float(k) * a + Float(k + 1) * b) / (a + b), (a + b) / total]
        k += 2
    }
    return out
}

func blurPass(vertical: Bool, sigma: Float, flags: Int, within: [Float]) -> [Float] {
    let t = taps(sigma)
    var out = [Float](repeating: 0, count: 140)
    (out[0], out[1], out[2], out[3]) = (vertical ? 0 : 1, vertical ? 1 : 0, Float(t.count / 2), flags & 1 != 0 ? 1 : 0)
    for (i, v) in t.prefix(128).enumerated() { out[4 + i] = v }
    if flags & 4 != 0, !vertical { for i in 0..<4 { out[132 + i] = within[i] } }
    out[136] = flags & 2 != 0 ? 1 : 0
    return out
}

func save(_ name: String, _ width: Int, _ height: Int, _ parts: [[UInt8]]) {
    let gap = 8, wide = parts.count * width + (parts.count - 1) * gap
    var all = [UInt8](repeating: 128, count: wide * height * 4)
    for (n, part) in parts.enumerated() {
        for y in 0..<height { for x in 0..<width * 4 { all[(y * wide + n * (width + gap)) * 4 + x] = x % 4 == 3 ? 255 : part[y * width * 4 + x] } }
    }
    let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    guard let context = CGContext(data: &all, width: wide, height: height, bitsPerComponent: 8, bytesPerRow: wide * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info.rawValue),
          let image = context.makeImage(), let out = CGImageDestinationCreateWithURL(folder.appendingPathComponent(name) as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
    CGImageDestinationAddImage(out, image, nil)
    CGImageDestinationFinalize(out)
}

try? FileManager.default.createDirectory(at: folder.appendingPathComponent("result"), withIntermediateDirectories: true)
var wrong = 0, seen = Set<String>(), lines: [String] = []
print("device \(device.name), \(ProcessInfo.processInfo.operatingSystemVersionString)")
for line in try text("cases/cases.txt").split(separator: "\n") {
    let f = line.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
    let (id, kind, name) = (f[0], f[1], f[2]), width = Int(f[3])!, height = Int(f[4])!, size = (Float(f[5])!, Float(f[6])!), time = Float(f[7])!, before = Int(f[8])!
    let arguments = f[10].split(separator: ",").map { Float($0)! }
    guard seen.insert(f[1...10].joined(separator: " ")).inserted else { continue }
    do {
        let target = texture(width, height), expected = [UInt8](try read("cases/\(id).out")), scale = Float(width) / size.0
        var content: MTLTexture?, contentScale = scale
        if before > 0 {
            let data = try read("cases/\(id).in")
            content = texture(before, data.count / 4 / before, .bgra8Unorm, data)
            contentScale = Float(before) / size.0
        }
        func uniforms(_ args: [Float]) -> [Float] { [size.0, size.1, time, scale] + (args + [Float](repeating: 0, count: 32)).prefix(32) + [contentScale, contentScale, Float(width), Float(height)] }
        if kind == "blur" {
            let source = content!, middle = texture(width, source.height), flags = Int(arguments[2])
            let within = [arguments[3] / size.0, arguments[4] / size.1, (arguments[3] + arguments[5]) / size.0, (arguments[4] + arguments[6]) / size.1]
            try draw(blurPipeline, into: middle, uniforms([]).enumerated().map { $0 == 39 ? Float(source.height) : $1 }, blur: blurPass(vertical: false, sigma: arguments[0] * Float(source.width) / size.0, flags: flags, within: within), content: source)
            try draw(blurPipeline, into: target, uniforms([]), blur: blurPass(vertical: true, sigma: arguments[1] * Float(source.height) / size.1, flags: flags, within: within), content: middle)
        } else {
            let slots = f[9] == "-" ? [] : f[9].split(separator: ",").map { $0.split(separator: ":").map { Int($0)! } }
            try draw(shader(name), into: target, uniforms(arguments), content: content, inputs: slots.map { (try input($0[0]), sampler($0[1], $0[2] == 1)) })
        }
        let shown = bytes(target)
        var most = 0, off = 0, sum = 0
        for (a, b) in zip(shown, expected) {
            let far = abs(Int(a) - Int(b))
            most = max(most, far)
            sum += far
            if far > allowed { off += 1 }
        }
        let share = Double(off) / Double(max(1, shown.count)) * 100, right = shown.count == expected.count && share <= 0.1
        if !right { wrong += 1 }
        lines.append("\(right ? "RIGHT" : "WRONG") \(id) \(kind) \(name) \(width)x\(height) most \(most), over \(allowed) levels: \(String(format: "%.3f", share)) %, mean \(String(format: "%.4f", Double(sum) / Double(max(1, shown.count))))")
        if shown.count == expected.count { save("result/\(id)-\(name == "-" ? "blur" : name).png", width, height, [shown, expected, zip(shown, expected).map { UInt8(min(255, abs(Int($0) - Int($1)) * 16)) }]) }
    } catch {
        wrong += 1
        lines.append("WRONG \(id) \(kind) \(name): \(error)")
    }
    print(lines.last!)
}
let last = "\(lines.count) cases, \(lines.count - wrong) right, \(wrong) wrong. In result/: Metal, Loom on Linux, the difference 16 times brighter"
print(last)
try (lines + [last]).joined(separator: "\n").write(to: folder.appendingPathComponent("result/result.txt"), atomically: true, encoding: .utf8)
exit(wrong == 0 ? 0 : 1)

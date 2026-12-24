import Metal
import XCTest
@testable import Loom3D

final class SceneVignetteMetalTests: XCTestCase {
    func testOrdinaryMultiplyMatchesNativeMetalOnUniformSamples() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal unavailable; native vignette not verified") }
        let metal = try XCTUnwrap(Metal3D.shared())
        let pipeline = try XCTUnwrap(metal.glyphResources(wait: true)?.vignette)
        let depthState = try XCTUnwrap(metal.ignoreDepth)
        let rgba: [UInt8] = [77, 123, 6, 160]
        for (w,h) in [(1,1), (3,3), (31,23), (128,96), (97,129)] {
            for strength: Float in [0.25, 0.5, 1] {
                let targetDescriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
                targetDescriptor.usage = .renderTarget
                targetDescriptor.storageMode = .shared
                let target = try XCTUnwrap(metal.device.makeTexture(descriptor: targetDescriptor))
                func attachment(_ format: MTLPixelFormat) throws -> MTLTexture {
                    let d = MTLTextureDescriptor()
                    d.textureType = .type2DMultisample
                    d.pixelFormat = format
                    d.width = w
                    d.height = h
                    d.sampleCount = Metal3D.sampleCount
                    d.storageMode = .private
                    d.usage = .renderTarget
                    return try XCTUnwrap(metal.device.makeTexture(descriptor: d))
                }
                let color = try attachment(.bgra8Unorm)
                let depth = try attachment(.depth32Float)
                let pass = MTLRenderPassDescriptor()
                pass.colorAttachments[0].texture = color
                pass.colorAttachments[0].resolveTexture = target
                pass.colorAttachments[0].loadAction = .clear
                pass.colorAttachments[0].storeAction = .multisampleResolve
                pass.colorAttachments[0].clearColor = MTLClearColor(red: Double(rgba[0])/255, green: Double(rgba[1])/255, blue: Double(rgba[2])/255, alpha: Double(rgba[3])/255)
                pass.depthAttachment.texture = depth
                pass.depthAttachment.loadAction = .clear
                pass.depthAttachment.clearDepth = 1
                pass.depthAttachment.storeAction = .dontCare
                let command = try XCTUnwrap(metal.queue.makeCommandBuffer())
                let encoder = try XCTUnwrap(command.makeRenderCommandEncoder(descriptor: pass))
                var uniforms = Uniforms3D()
                uniforms.clock.y = strength
                encoder.setRenderPipelineState(pipeline)
                encoder.setDepthStencilState(depthState)
                encoder.setCullMode(.none)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms3D>.stride, index: 0)
                encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                encoder.endEncoding()
                command.commit()
                command.waitUntilCompleted()
                XCTAssertEqual(command.status, .completed)
                XCTAssertNil(command.error)
                var gpu = [UInt8](repeating: 0, count: w*h*4)
                target.getBytes(&gpu, bytesPerRow: w*4, from: MTLRegionMake2D(0,0,w,h), mipmapLevel: 0)
                for i in stride(from: 0, to: gpu.count, by: 4) { gpu.swapAt(i, i+2) }
                var cpu = [UInt8]()
                for _ in 0..<w*h { cpu += rgba }
                XCTAssertTrue(SceneVignette3D.apply(strength, width: w, height: h, pixels: &cpu))
                let delta = zip(cpu, gpu).reduce(0) { max($0, abs(Int($1.0)-Int($1.1))) }
                XCTAssertLessThanOrEqual(delta, 1, "actual native pipeline \(w)x\(h), intensity \(strength)")
                for i in stride(from: 3, to: gpu.count, by: 4) {
                    XCTAssertEqual(cpu[i], rgba[3])
                    XCTAssertEqual(gpu[i], rgba[3])
                }
                print("Vignette CPU/Metal on \(metal.device.name), \(w)x\(h), intensity \(strength), maximum byte delta \(delta)")
            }
        }
    }
}

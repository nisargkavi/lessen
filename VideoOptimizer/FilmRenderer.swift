import MetalKit

/// Shared by the live view and the offscreen icon renderer.
final class FilmRenderer {
    struct Uniforms {
        var canvas: SIMD4<Float>
        var motion: SIMD4<Float>
        var effect: SIMD4<Float>
    }

    let device: any MTLDevice
    private let pipeline: any MTLRenderPipelineState
    private let queue: any MTLCommandQueue
    private let blank: any MTLTexture
    private var still: (any MTLTexture)?
    private weak var lastPoster: CGImage?

    init?(device: any MTLDevice, shaderURL: URL) throws {
        guard let queue = device.makeCommandQueue(),
              let blank = device.makeTexture(descriptor: .texture2DDescriptor(
                pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false))
        else { return nil }
        self.queue = queue
        self.blank = blank
        self.device = device
        let code = try String(contentsOf: shaderURL, encoding: .utf8)
        let library = try device.makeLibrary(source: code, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "fullscreen")
        descriptor.fragmentFunction = library.makeFunction(name: "soapFilm")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
    }

    func updatePoster(_ image: CGImage?) {
        if lastPoster === image, image != nil { return }
        lastPoster = image
        guard let image else { still = nil; return }
        still = try? MTKTextureLoader(device: device).newTexture(
            cgImage: image, options: [.SRGB: false, .origin: MTKTextureLoader.Origin.topLeft]
        )
    }

    func encode(to target: any MTLTexture, at time: Float, motion: SIMD4<Float>,
                burst: Float = 0, moving: Bool = true, icon: Bool = false) -> (any MTLCommandBuffer)? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeRenderCommandEncoder(descriptor: pass)
        else { return nil }
        let texture = still ?? blank
        let aspect = Float(texture.width) / Float(texture.height)
        var uniforms = Uniforms(
            canvas: [Float(target.width), Float(target.height), time, aspect],
            motion: motion, effect: [burst, moving ? 1 : 0, icon ? 1 : 0, 0]
        )
        if still == nil { uniforms.motion.w = 0 }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return buffer
    }
}

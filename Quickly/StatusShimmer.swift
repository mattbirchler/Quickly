import AppKit
import Metal
import QuartzCore

/// Color that flows through the launcher's logo, with a few sparkles
/// on it when it's at rest.
/// The logo is drawn as usual and used as a stencil, so every state keeps
/// its shape. It's mostly shades of the theme's accent, with a small splash of
/// a neighboring color now and then.
final class StatusShimmer {
    /// Matches `Uniforms` in StatusShimmer.metal.
    private struct Uniforms {
        var accent, shade, first, second: SIMD4<Float>
        var size, time, amount, sparkles: Float
    }

    /// The parts that take a while to make, made once at launch.
    struct Engine: Sendable {
        let device: any MTLDevice
        let queue: any MTLCommandQueue
        let pipeline: any MTLRenderPipelineState

        /// Nil where there's no Metal. The logo is then its plain self.
        @concurrent nonisolated static func make() async -> Engine? {
            guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
                  let library = device.makeDefaultLibrary() else { return nil }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "shimmerVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "shimmerFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            guard let pipeline = try? await device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
            return Engine(device: device, queue: queue, pipeline: pipeline)
        }
    }

    let layer = CAMetalLayer()
    private let engine: Engine
    /// Three, so one can be filled while the GPU still reads another.
    private var stencils: [any MTLTexture] = []
    private var stencil = 0
    private var canvas: CGContext?
    private var colors = [SIMD4<Float>](repeating: .zero, count: 4)

    init(engine: Engine) {
        self.engine = engine
        layer.device = engine.device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.framebufferOnly = true
        layer.isHidden = true
        // Fades and moves come from the shader and the view, not Core Animation.
        layer.actions = ["hidden": NSNull(), "bounds": NSNull(), "position": NSNull(), "contents": NSNull()]
    }

    func fit(_ bounds: CGRect, scale: CGFloat) {
        layer.frame = bounds
        layer.contentsScale = scale
        let width = Int((bounds.width * scale).rounded()), height = Int((bounds.height * scale).rounded())
        guard width > 0, height > 0, canvas?.width != width || canvas?.height != height else { return }
        layer.drawableSize = CGSize(width: width, height: height)
        canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                           space: CGColorSpaceCreateDeviceRGB(),
                           bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        // Drawing is flipped, like the view.
        canvas?.translateBy(x: 0, y: CGFloat(height))
        canvas?.scaleBy(x: scale, y: -scale)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        stencils = (0..<3).compactMap { _ in engine.device.makeTexture(descriptor: descriptor) }
    }

    /// - Parameter accent: already resolved for the current appearance.
    func setAccent(_ accent: NSColor) {
        guard let accent = accent.usingColorSpace(.sRGB) else { return }
        let hue = accent.hueComponent, saturation = accent.saturationComponent, brightness = accent.brightnessComponent
        func color(_ hue: CGFloat, _ saturation: CGFloat, _ brightness: CGFloat) -> NSColor {
            // Through sRGB by hand: this initializer's own space is the same one.
            NSColor(colorSpace: .sRGB, hue: (hue + 1).truncatingRemainder(dividingBy: 1), saturation: saturation, brightness: brightness, alpha: 1)
        }
        let neighbors: [NSColor]
        if saturation < 0.15 {
            // Black, white and gray have no neighbors, so they get violet and blue.
            let level = brightness < 0.5 ? 0.78 : 1
            neighbors = [color(0.74, 0.55, level), color(0.55, 0.6, level)]
        } else {
            let strong = max(0.5, saturation)
            neighbors = [color(hue - 0.085, strong, max(0.7, brightness)), color(hue + 0.085, strong, max(0.7, brightness))]
        }
        // Light accents shade darker and dark ones lighter, so it shows on both.
        let luminance = 0.2126 * accent.redComponent + 0.7152 * accent.greenComponent + 0.0722 * accent.blueComponent
        let shade = accent.blended(withFraction: luminance > 0.4 ? 0.42 : 0.4, of: luminance > 0.4 ? .black : .white)?.usingColorSpace(.sRGB) ?? accent
        colors = ([accent, shade] + neighbors).map {
            SIMD4(Float($0.redComponent), Float($0.greenComponent), Float($0.blueComponent), 1)
        }
    }

    /// Takes the logo's current shape. Only needed when it has changed.
    func cut(_ draw: (CGContext) -> Void) {
        guard let canvas, let data = canvas.data, stencils.count == 3 else { return }
        canvas.clear(CGRect(x: 0, y: 0, width: canvas.width, height: canvas.height))
        draw(canvas)
        stencil = (stencil + 1) % stencils.count
        stencils[stencil].replace(region: MTLRegionMake2D(0, 0, canvas.width, canvas.height), mipmapLevel: 0,
                                  withBytes: data, bytesPerRow: canvas.bytesPerRow)
    }

    /// - Parameter amount: 0 is the plain logo in the accent color.
    /// - Returns: whether a frame is on its way to the display.
    func render(time: Double, amount: CGFloat, sparkles: CGFloat) -> Bool {
        guard stencils.count == 3, let drawable = layer.nextDrawable(), let buffer = engine.queue.makeCommandBuffer() else { return false }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        var uniforms = Uniforms(accent: colors[0], shade: colors[1], first: colors[2], second: colors[3],
                                size: Float(layer.bounds.width), time: Float(time), amount: Float(amount), sparkles: Float(sparkles))
        encoder.setRenderPipelineState(engine.pipeline)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentTexture(stencils[stencil], index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
        return true
    }
}

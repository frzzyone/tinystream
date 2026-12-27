import AVFoundation
import Metal
import QuartzCore
import SwiftUI

/// Splits interlaced TV frames into their two fields on the GPU.
///
/// Rows the wanted field lacks come from the other field where the picture is still, and from the
/// rows above and below where it moves.
@MainActor
final class FieldRenderer {
    struct Frame {
        let luma: MTLTexture, chroma: MTLTexture
        let isSD: Bool
        fileprivate let owners: [Any] // the textures are only valid while these live
    }

    let device: MTLDevice
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let cache: CVMetalTextureCache

    init?() {
        var cache: CVMetalTextureCache?
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = try? device.makeLibrary(source: Self.shader, options: nil),
              CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess, let cache
        else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "corner")
        descriptor.fragmentFunction = library.makeFunction(name: "field")
        descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        (self.device, self.queue, self.pipeline, self.cache) = (device, queue, pipeline, cache)
    }

    func frame(_ buffer: CVPixelBuffer) -> Frame? {
        func plane(_ index: Int, _ format: MTLPixelFormat) -> CVMetalTexture? {
            var texture: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(
                nil, cache, buffer, nil, format, CVPixelBufferGetWidthOfPlane(buffer, index),
                CVPixelBufferGetHeightOfPlane(buffer, index), index, &texture)
            return texture
        }
        guard let y = plane(0, .r8Unorm), let c = plane(1, .rg8Unorm),
              let luma = CVMetalTextureGetTexture(y), let chroma = CVMetalTextureGetTexture(c)
        else { return nil }
        let matrix = CVBufferCopyAttachment(buffer, kCVImageBufferYCbCrMatrixKey, nil) as? String
        return Frame(luma: luma, chroma: chroma,
                     isSD: matrix == kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String, owners: [y, c, buffer])
    }

    func draw(_ frame: Frame, previous: Frame, bottomField: Bool, into target: MTLTexture) -> MTLCommandBuffer? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        guard let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encoder.setRenderPipelineState(pipeline)
        for (i, texture) in [frame.luma, previous.luma, frame.chroma, previous.chroma].enumerated() {
            encoder.setFragmentTexture(texture, index: i)
        }
        var options = SIMD2<Int32>(bottomField ? 1 : 0, frame.isSD ? 1 : 0)
        encoder.setFragmentBytes(&options, length: MemoryLayout.size(ofValue: options), index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
        nonisolated(unsafe) let keep = (frame, previous)
        commands.addCompletedHandler { _ in _ = keep }
        return commands
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Corner { float4 position [[position]]; float2 uv; };

    vertex Corner corner(uint id [[vertex_id]]) {
        float2 p = float2(id & 1, id >> 1);
        return { float4(p.x * 2 - 1, 1 - p.y * 2, 0, 1), p };
    }

    static float4 pixel(texture2d<float> now, texture2d<float> old, int2 p, int field) {
        int2 last = int2(now.get_width(), now.get_height()) - 1;
        p = clamp(p, int2(0), last);
        float4 here = now.read(uint2(p));
        if ((p.y & 1) == field) return here;
        uint2 up = uint2(p.x, p.y > 0 ? p.y - 1 : p.y + 1), down = uint2(p.x, p.y < last.y ? p.y + 1 : p.y - 1);
        float4 a = now.read(up), b = now.read(down);
        float4 change = max(abs(here - old.read(uint2(p))), max(abs(a - old.read(up)), abs(b - old.read(down))));
        return mix(here, (a + b) / 2, smoothstep(0.0, 0.012, max(change.x, change.y)));
    }

    static float4 smooth(texture2d<float> now, texture2d<float> old, float2 uv, int field) {
        float2 at = uv * float2(now.get_width(), now.get_height()) - 0.5, f = fract(at);
        int2 p = int2(floor(at));
        return mix(mix(pixel(now, old, p, field), pixel(now, old, p + int2(1, 0), field), f.x),
                   mix(pixel(now, old, p + int2(0, 1), field), pixel(now, old, p + int2(1, 1), field), f.x), f.y);
    }

    fragment float4 field(Corner in [[stage_in]], constant int2 &options [[buffer(0)]],
                          texture2d<float> luma [[texture(0)]], texture2d<float> oldLuma [[texture(1)]],
                          texture2d<float> chroma [[texture(2)]], texture2d<float> oldChroma [[texture(3)]]) {
        float y = (smooth(luma, oldLuma, in.uv, options.x).r * 255 - 16) / 219;
        float2 c = (smooth(chroma, oldChroma, in.uv, options.x).rg * 255 - 128) / 224;
        float kr = options.y ? 0.299 : 0.2126, kb = options.y ? 0.114 : 0.0722;
        float r = y + 2 * (1 - kr) * c.y, b = y + 2 * (1 - kb) * c.x;
        return float4(saturate(float3(r, (y - kr * r - kb * b) / (1 - kr - kb), b)), 1);
    }
    """
}

#if os(macOS)
typealias PlatformView = NSView
#else
typealias PlatformView = UIView
#endif

/// Covers the system player’s picture, but not its controls, with a deinterlaced one.
/// If frames stop arriving it hides, and the system’s own picture shows.
final class DeinterlacedView: PlatformView {
    private let player: AVPlayer
    private let videoBounds: () -> CGRect
    private let renderer: FieldRenderer
    private let metal = CAMetalLayer()
    private var link: CADisplayLink?
    private var item: AVPlayerItem?
    private var output: AVPlayerItemVideoOutput?
    private var frame1: FieldRenderer.Frame?, frame0: FieldRenderer.Frame?
    private var shownAt = 0.0, length = 0.04, attachedAt = 0.0
    private var drawn: (time: Double, bottom: Bool, size: CGSize)?

    init?(player: AVPlayer, videoBounds: @escaping () -> CGRect) {
        guard let renderer = FieldRenderer() else { return nil }
        (self.player, self.videoBounds, self.renderer) = (player, videoBounds, renderer)
        super.init(frame: .zero)
        metal.device = renderer.device
        metal.pixelFormat = .bgra8Unorm
        metal.colorspace = CGColorSpace(name: CGColorSpace.itur_709)
        metal.isHidden = true
        #if os(macOS)
        wantsLayer = true
        layer?.addSublayer(metal)
        #else
        isUserInteractionEnabled = false
        layer.addSublayer(metal)
        #endif
    }

    required init?(coder: NSCoder) { nil }

    #if os(macOS)
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func viewDidMoveToWindow() { restart() }
    private var pixelScale: CGFloat { window?.backingScaleFactor ?? 2 }
    private func makeLink() -> CADisplayLink { displayLink(target: self, selector: #selector(tick)) }
    #else
    override func didMoveToWindow() { restart() }
    private var pixelScale: CGFloat { traitCollection.displayScale }
    private func makeLink() -> CADisplayLink { CADisplayLink(target: self, selector: #selector(tick)) }
    #endif

    private func restart() {
        link?.invalidate() // it retains this view
        link = nil
        guard window != nil else { return attach(nil) }
        link = makeLink()
        // 50 fields a second spread more evenly over 120 Hz than 60.
        link?.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link?.add(to: .main, forMode: .common)
    }

    private func attach(_ new: AVPlayerItem?) {
        if let output { item?.remove(output) }
        (item, output, frame1, frame0, drawn) = (new, nil, nil, nil, nil)
        metal.isHidden = true
        guard let new else { return }
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        new.add(output)
        (self.output, attachedAt) = (output, CACurrentMediaTime())
    }

    @objc private func tick(_ link: CADisplayLink) {
        if player.currentItem !== item { attach(player.currentItem) }
        guard let output else { return }
        let time = output.itemTime(forHostTime: link.targetTimestamp)
        var shown = CMTime.zero
        if output.hasNewPixelBuffer(forItemTime: time),
           let buffer = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: &shown),
           let frame = renderer.frame(buffer) {
            let step = shown.seconds - shownAt
            if step > 0.03, step < 0.045 { length = step }
            (frame0, frame1, shownAt) = (frame1 ?? frame, frame, shown.seconds)
        } else if player.timeControlStatus == .playing, time.seconds - shownAt > 0.5,
                  CACurrentMediaTime() - attachedAt > 2 {
            return attach(item) // the output can go quiet after a spell in the background
        }
        draw(at: time.seconds)
    }

    private func draw(at time: Double) {
        guard let frame1, let frame0 else { return }
        // ponytail: the top field first, as broadcast HD and PAL are; read the order from the
        // stream if a bottom-field-first channel ever judders.
        let bottom = time - shownAt >= length / 2
        let bounds = videoBounds()
        let size = CGSize(width: (bounds.width * pixelScale).rounded(), height: (bounds.height * pixelScale).rounded())
        guard size.width >= 1, size.height >= 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if metal.frame != bounds { metal.frame = bounds }
        if let drawn, drawn == (shownAt, bottom, size) { return }
        if metal.drawableSize != size { metal.drawableSize = size }
        guard let drawable = metal.nextDrawable(),
              let commands = renderer.draw(frame1, previous: frame0, bottomField: bottom, into: drawable.texture)
        else { return }
        commands.present(drawable)
        commands.commit()
        drawn = (shownAt, bottom, size)
        metal.isHidden = false
    }
}

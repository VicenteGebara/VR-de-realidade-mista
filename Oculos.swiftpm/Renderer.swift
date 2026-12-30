import ARKit
import MetalKit
import SceneKit

/// Draws one or two eyes: the camera picture behind, the door between two worlds, then the 3D things on top.
@MainActor
final class Renderer {
    struct Eye {
        var projection: M4
        var pose: M4            // where the eye is in the room
        var node: SCNNode       // camera in the room scene
        var otherNode: SCNNode  // the same camera in the world behind the door
    }

    struct Picture {
        var eyes: [Eye]
        var room: Bool              // show the camera; otherwise a dark room
        var inside: Bool            // standing in the other world
        var door: [V3]              // outline in the room, empty when there is no door
        var ghost: Float            // how much of the real room shines through while inside
        var showOther: Bool
        // How the warped pair sits on the screen. Nil for a single, full-screen picture.
        var lens: (view: CGRect, shift: Float, warp: Float)?
        var time: TimeInterval
        /// A real page lies over the picture, and both must reach the screen in the same instant.
        var together = false
    }

    let device: MTLDevice
    let room: SCNRenderer, other: SCNRenderer
    private let queue: MTLCommandQueue
    private let back: MTLRenderPipelineState, final: MTLRenderPipelineState
    private var cache: CVMetalTextureCache?
    private var luma: CVMetalTexture?, chroma: CVMetalTexture?
    private var colour: [MTLTexture] = [], beyond: MTLTexture?
    private let blank: MTLTexture
    private let slots = DispatchSemaphore(value: 2)
    private var pace = Pace()
    // From a direction seen on the screen to a place in the camera picture.
    private var turn = SIMD4<Float>(1, 0, 0, 1), optics = SIMD4<Float>(0.75, 1, 0.5, 0.5), hasCamera = false

    static let format = MTLPixelFormat.bgra8Unorm_srgb

    init?(roomScene: SCNScene, otherScene: SCNScene) {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue(), let lib = try? d.makeLibrary(source: Renderer.shaders, options: nil) else { return nil }
        device = d; queue = q
        func pipe(_ v: String, _ f: String) -> MTLRenderPipelineState? {
            let p = MTLRenderPipelineDescriptor()
            p.vertexFunction = lib.makeFunction(name: v); p.fragmentFunction = lib.makeFunction(name: f)
            p.colorAttachments[0].pixelFormat = Renderer.format
            return try? d.makeRenderPipelineState(descriptor: p)
        }
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)
        guard let a = pipe("corners", "backdrop"), let b = pipe("corners", "lens"), let w = d.makeTexture(descriptor: t) else { return nil }
        back = a; final = b; blank = w
        room = SCNRenderer(device: d, options: nil); room.scene = roomScene; room.isPlaying = true
        other = SCNRenderer(device: d, options: nil); other.scene = otherScene; other.isPlaying = true
        CVMetalTextureCacheCreate(nil, nil, d, nil, &cache)
    }

    func take(_ frame: ARFrame, head: M4) {
        let b = frame.capturedImage
        guard let cache, CVPixelBufferGetPlaneCount(b) >= 2 else { return }
        func plane(_ i: Int, _ f: MTLPixelFormat) -> CVMetalTexture? {
            var t: CVMetalTexture?
            CVMetalTextureCacheCreateTextureFromImage(nil, cache, b, nil, f, CVPixelBufferGetWidthOfPlane(b, i), CVPixelBufferGetHeightOfPlane(b, i), i, &t)
            return t
        }
        luma = plane(0, .r8Unorm); chroma = plane(1, .rg8Unorm)
        let k = frame.camera.intrinsics, w = Float(frame.camera.imageResolution.width), h = Float(frame.camera.imageResolution.height)
        optics = SIMD4(k[0][0] / w, k[1][1] / h, k[2][0] / w, k[2][1] / h)
        let m = frame.camera.transform.inverse * head
        turn = SIMD4(m.columns.0.x, m.columns.1.x, m.columns.0.y, m.columns.1.y)
        hasCamera = luma != nil && chroma != nil
    }

    private func makeTargets(_ w: Int, _ h: Int, _ n: Int) {
        if let c = colour.first, c.width == w, c.height == h, colour.count == n { return }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: Renderer.format, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
        colour = (0..<n).compactMap { _ in device.makeTexture(descriptor: d) }
        beyond = device.makeTexture(descriptor: d)
    }

    /// SceneKit brings its own depth buffer, because how it stores depth is its own affair.
    private func pass(_ t: MTLTexture, clear: Bool) -> MTLRenderPassDescriptor {
        let p = MTLRenderPassDescriptor()
        p.colorAttachments[0].texture = t; p.colorAttachments[0].storeAction = .store
        p.colorAttachments[0].loadAction = clear ? .clear : .load
        p.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        return p
    }

    func draw(_ pic: Picture, in view: MTKView) {
        guard !pic.eyes.isEmpty, let buffer = queue.makeCommandBuffer() else { return }
        let full = view.drawableSize
        let w = Int(pic.lens.map { $0.view.width / 2 } ?? full.width), h = Int(pic.lens?.view.height ?? full.height)
        guard w > 8, h > 8 else { return }
        // Waiting here would hold up touches and hands too, so a late picture is left out.
        guard slots.wait(timeout: .now()) == .success else { _ = pace.skipped(); return }
        // The room is drawn smaller than the screen and stretched at the end.
        let tw = max(8, Int(Float(w) * pace.scale)), th = max(8, Int(Float(h) * pace.scale))
        makeTargets(tw, th, pic.eyes.count)
        guard colour.count == pic.eyes.count, let beyond else { slots.signal(); return }
        // The camera textures must outlive the drawing.
        let keep = (luma, chroma), slots = self.slots
        buffer.addCompletedHandler { [weak self] b in
            _ = keep; slots.signal(); let took = b.gpuEndTime - b.gpuStartTime
            DispatchQueue.main.async { _ = self?.pace.drew(took) }
        }

        // What was moved for this picture must be in this picture. Otherwise the things show where the last one had them,
        // while the camera already shows the new view, and they seem to follow the iPad.
        SCNTransaction.flush()
        let box = CGRect(x: 0, y: 0, width: tw, height: th)
        room.update(atTime: pic.time)
        if pic.showOther { other.update(atTime: pic.time) }
        for (i, eye) in pic.eyes.enumerated() {
            if pic.showOther {
                other.pointOfView = eye.otherNode
                other.render(withViewport: box, commandBuffer: buffer, passDescriptor: pass(beyond, clear: true))
            }
            if let e = buffer.makeRenderCommandEncoder(descriptor: pass(colour[i], clear: true)) {
                e.setRenderPipelineState(back)
                e.setFragmentTexture(luma.flatMap(CVMetalTextureGetTexture) ?? blank, index: 0)
                e.setFragmentTexture(chroma.flatMap(CVMetalTextureGetTexture) ?? blank, index: 1)
                e.setFragmentTexture(pic.showOther ? beyond : blank, index: 2)
                let real: Float = pic.room && hasCamera ? 1 : 0
                backdrop(e, eye, Renderer.fullScreen, camera: pic.inside ? pic.ghost * real : 1, real: real, tw, th)
                if !pic.door.isEmpty { backdrop(e, eye, fan(pic.door, eye), camera: pic.inside ? 1 : 0, real: real, tw, th) }
                e.endEncoding()
            }
            room.pointOfView = eye.node
            room.render(withViewport: box, commandBuffer: buffer, passDescriptor: pass(colour[i], clear: false))
        }

        if view.presentsWithTransaction != pic.together { view.presentsWithTransaction = pic.together }
        var last: CAMetalDrawable?
        if let target = view.currentRenderPassDescriptor, let e = buffer.makeRenderCommandEncoder(descriptor: target) {
            e.setRenderPipelineState(final)
            var corners = Renderer.fullScreen
            e.setVertexBytes(&corners, length: MemoryLayout<SIMD4<Float>>.stride * corners.count, index: 0)
            for i in pic.eyes.indices {
                var v = SIMD4<Float>(0, 1, 0, 0) // lens shift, aspect, warp, edge
                if let l = pic.lens {
                    e.setViewport(MTLViewport(originX: Double(l.view.minX) + Double(i * w), originY: Double(l.view.minY), width: Double(w), height: Double(h), znear: 0, zfar: 1))
                    e.setScissorRect(clip(Int(l.view.minX) + i * w, Int(l.view.minY), w, h, full))
                    v = SIMD4(i == 0 ? -l.shift : l.shift, Float(w) / Float(h), l.warp, 1)
                }
                var place = SIMD4<Float>(Float(pic.lens?.view.minX ?? 0) + Float(i * w), Float(pic.lens?.view.minY ?? 0), Float(w), Float(h))
                e.setFragmentBytes(&v, length: 16, index: 0); e.setFragmentBytes(&place, length: 16, index: 1)
                e.setFragmentTexture(colour[i], index: 0)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            }
            e.endEncoding()
            if let d = view.currentDrawable { if pic.together { last = d } else { buffer.present(d) } }
        }
        buffer.commit()
        if let last { buffer.waitUntilScheduled(); last.present() }
    }

    private func clip(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ full: CGSize) -> MTLScissorRect {
        let a = max(0, x), b = max(0, y)
        return MTLScissorRect(x: a, y: b, width: max(1, min(w, Int(full.width) - a)), height: max(1, min(h, Int(full.height) - b)))
    }

    private func backdrop(_ e: MTLRenderCommandEncoder, _ eye: Eye, _ corners: [SIMD4<Float>], camera: Float, real: Float, _ w: Int, _ h: Int) {
        guard !corners.isEmpty else { return }
        var c = corners; let p = eye.projection
        var u: [SIMD4<Float>] = [SIMD4(p[0][0], p[1][1], p[2][0], p[2][1]), turn, optics, SIMD4(camera, real, Float(w), Float(h))]
        e.setVertexBytes(&c, length: MemoryLayout<SIMD4<Float>>.stride * c.count, index: 0)
        e.setFragmentBytes(&u, length: 64, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: c.count)
    }

    /// The doorway as triangles around its middle, in screen space. Depth is set so that only parts in front are kept.
    private func fan(_ outline: [V3], _ eye: Eye) -> [SIMD4<Float>] {
        let m = eye.projection * eye.pose.inverse
        func at(_ p: V3) -> SIMD4<Float> { var c = m * SIMD4(p, 1); c.z = c.w * 0.5; return c }
        let mid = at(outline.reduce(V3(), +) / Float(outline.count)), pts = outline.prefix(80).map(at)
        return pts.indices.flatMap { [mid, pts[$0], pts[($0 + 1) % pts.count]] }
    }

    static let fullScreen: [SIMD4<Float>] = [SIMD4(-1, -1, 0.5, 1), SIMD4(3, -1, 0.5, 1), SIMD4(-1, 3, 0.5, 1)]

    // Compiled when the app starts, so the project has no separate shader file to lose.
    static let shaders = """
    #include <metal_stdlib>
    using namespace metal;
    struct V { float4 p [[position]]; };
    vertex V corners(uint i [[vertex_id]], constant float4 *c [[buffer(0)]]) { V v; v.p = c[i]; return v; }
    constexpr sampler linearly(filter::linear, address::clamp_to_edge);

    // u[0] projection, u[1] turn between screen and sensor, u[2] camera optics, u[3] camera share, camera on, size
    fragment float4 backdrop(V v [[stage_in]], constant float4 *u [[buffer(0)]], texture2d<float> luma [[texture(0)]],
                             texture2d<float> chroma [[texture(1)]], texture2d<float> beyond [[texture(2)]]) {
        float2 uv = v.p.xy / u[3].zw;
        float2 ndc = float2(uv.x * 2 - 1, 1 - uv.y * 2);
        float2 ray = (ndc + u[0].zw) / u[0].xy;
        float2 s = float2(u[1].x * ray.x + u[1].y * ray.y, u[1].z * ray.x + u[1].w * ray.y);
        float2 c = float2(s.x * u[2].x + u[2].z, -s.y * u[2].y + u[2].w);
        float3 dark = float3(0.0080, 0.0075, 0.0110), here = dark;
        if (u[3].y > 0.5) {
            float2 e = smoothstep(float2(0), float2(0.01), c) * smoothstep(float2(0), float2(0.01), 1.0 - c);
            float y = luma.sample(linearly, c).r;
            float2 k = chroma.sample(linearly, c).rg - 0.5;
            float3 rgb = float3(y + 1.402 * k.y, y - 0.3441 * k.x - 0.7141 * k.y, y + 1.772 * k.x);
            here = mix(dark, pow(clamp(rgb, 0.0, 1.0), float3(2.2)), e.x * e.y);
        }
        return float4(mix(beyond.sample(linearly, uv).rgb, here, u[3].x), 1);
    }

    // The lens spreads the picture, so it is squeezed here by the same amount.
    fragment float4 lens(V v [[stage_in]], constant float4 &o [[buffer(0)]], constant float4 &r [[buffer(1)]], texture2d<float> map [[texture(0)]]) {
        float2 uv = (v.p.xy - r.xy) / r.zw;
        if (o.w < 0.5) return float4(map.sample(linearly, uv).rgb, 1);
        float2 p = float2(uv.x * 2 - 1, 1 - uv.y * 2), q = float2(p.x * o.y - o.x, p.y);
        float d = dot(q, q);
        q *= (1 + o.z * d + o.z * 0.4 * d * d) / (1 + o.z * 1.4);
        float2 t = float2(q.x / o.y, -q.y) * 0.5 + 0.5;
        float2 e = smoothstep(float2(0), float2(0.02), t) * smoothstep(float2(0), float2(0.02), 1.0 - t);
        return float4(map.sample(linearly, t).rgb * e.x * e.y, 1);
    }
    """
}

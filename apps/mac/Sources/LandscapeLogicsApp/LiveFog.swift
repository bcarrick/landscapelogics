// Real-time Metal post-process for the live 3D view:
// 1. Exponential-squared atmospheric distance fog & gentle aerial perspective.
// 2. Architectural photography filmic tone curve (warm highlight roll-off, rich foliage/stone
//    contrast, subtle shadow cooling, golden-hour warmth, and whisper-light optical vignette).

import AppKit
import Metal
import RealityKit
import simd

/// Thread-safe: RealityKit may call `process` on its render thread.
final class LiveFog: @unchecked Sendable {
    struct Params {
        var invProjection: simd_float4x4
        var color: SIMD4<Float>
        var density: Float
        var exposure: Float
        var golden: Float
        var night: Float
        var isEncodedTarget: UInt32
        var pad0: UInt32 = 0
        var pad1: UInt32 = 0
        var pad2: UInt32 = 0
    }

    private var colorLinear = SIMD4<Float>(0.62, 0.78, 0.92, 1)
    private var colorEncoded = SIMD4<Float>(0.82, 0.90, 0.96, 1)
    private var density: Float = 0
    private var exposure: Float = 1.0
    private var golden: Float = 0.0
    private var night: Float = 0.0
    private var pipelines: [Bool: MTLComputePipelineState] = [:]
    private var failed = false
    private let lock = NSLock()

    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Params {
        float4x4 invProjection;
        float4 color;
        float density;
        float exposure;
        float golden;
        float night;
        uint isEncodedTarget;
        uint pad0;
        uint pad1;
        uint pad2;
    };

    static inline float3 srgbToLinear(float3 c) {
        float3 lo = c / 12.92;
        float3 hi = pow(max(c + 0.055, 0.0) / 1.055, 2.4);
        return select(hi, lo, c <= 0.04045);
    }

    static inline float3 linearToSrgb(float3 c) {
        c = max(c, 0.0);
        float3 lo = c * 12.92;
        float3 hi = 1.055 * pow(c, 1.0 / 2.4) - 0.055;
        return select(hi, lo, c <= 0.0031308);
    }

    static float4 applyGrade(float4 c, float d, uint2 gid, uint2 size, constant Params& p) {
        float2 uv = (float2(gid) + 0.5) / float2(size);
        bool isSky = (d <= 0.0 || d >= 1.0);
        float3 col = p.isEncodedTarget != 0 ? srgbToLinear(c.rgb) : max(c.rgb, 0.0);

        // 1. Atmospheric distance fog + gentle aerial perspective on scene geometry.
        if (!isSky && p.density > 0.0) {
            float4 v = p.invProjection * float4(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, d, 1.0);
            float dist = length(v.xyz / v.w);
            float x = p.density * dist;
            float f = 1.0 - exp(-x * x);
            col = mix(col, p.color.rgb, clamp(f, 0.0, 0.92));
        }

        // 2. Exposure adjustment (live slider).
        col *= clamp(p.exposure, 0.35, 2.2);

        // 3. Architectural color grade (gentle S-curve contrast + selective vibrance + sunlight warmth).
        // Preserve sky cleanly while giving architecture & landscaping crisp depth.
        float gradeStrength = isSky ? 0.35 : 1.0;
        float luma = dot(col, float3(0.2126, 0.7152, 0.0722));
        // Subtle filmic highlight roll-off to avoid chalky blown-out concrete or stucco.
        float3 rolled = col / (1.0 + col * (isSky ? 0.05 : 0.14));
        // Gentle midtone contrast around 0.18 linear gray.
        float3 contrasted = pow(max(rolled / 0.18, 0.0), 1.06) * 0.18;
        col = mix(col, contrasted, gradeStrength);

        // Selective vibrance: boosts muted natural greens/terracotta without neon clipping.
        float maxC = max(col.r, max(col.g, col.b));
        float minC = min(col.r, min(col.g, col.b));
        float sat = (maxC > 1e-4) ? (maxC - minC) / maxC : 0.0;
        float vibAmt = (0.14 * (1.0 - sat) * (1.0 - p.night * 0.6)) * gradeStrength;
        luma = dot(col, float3(0.2126, 0.7152, 0.0722));
        col = max(mix(float3(luma), col, 1.0 + vibAmt), 0.0);

        // Subtle warm-key / cool-shadow split tone (signature VizTerra / DSLR daylight look).
        float shadowMask = clamp(1.0 - luma * 3.5, 0.0, 1.0) * (1.0 - p.night * 0.5);
        float highMask = clamp(luma * 1.4, 0.0, 1.0);
        float3 coolShadow = float3(0.96, 0.99, 1.05);
        float3 warmKey = mix(float3(1.02, 1.005, 0.975), float3(1.10, 0.98, 0.86), p.golden);
        col *= mix(float3(1.0), coolShadow, shadowMask * 0.28 * gradeStrength);
        col *= mix(float3(1.0), warmKey, highMask * 0.35 * gradeStrength);

        // Whisper-light optical vignette to focus the eye on the yard.
        float2 centered = uv * 2.0 - 1.0;
        float vig = 1.0 - dot(centered, centered) * 0.045;
        col *= clamp(vig, 0.88, 1.0);

        float3 outRgb = p.isEncodedTarget != 0 ? linearToSrgb(clamp(col, 0.0, 1.0)) : col;
        return float4(outRgb, c.a);
    }

    kernel void fogDepth(texture2d<float, access::read> src [[texture(0)]],
                         depth2d<float, access::read> depth [[texture(1)]],
                         texture2d<float, access::write> dst [[texture(2)]],
                         constant Params& p [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
        uint2 size = uint2(dst.get_width(), dst.get_height());
        if (gid.x >= size.x || gid.y >= size.y) return;
        uint2 dg = min(uint2(float2(gid) * float2(depth.get_width(), depth.get_height()) / float2(size)),
                       uint2(depth.get_width() - 1, depth.get_height() - 1));
        dst.write(applyGrade(src.read(gid), depth.read(dg), gid, size, p), gid);
    }

    kernel void fogFloat(texture2d<float, access::read> src [[texture(0)]],
                         texture2d<float, access::read> depth [[texture(1)]],
                         texture2d<float, access::write> dst [[texture(2)]],
                         constant Params& p [[buffer(0)]],
                         uint2 gid [[thread_position_in_grid]]) {
        uint2 size = uint2(dst.get_width(), dst.get_height());
        if (gid.x >= size.x || gid.y >= size.y) return;
        uint2 dg = min(uint2(float2(gid) * float2(depth.get_width(), depth.get_height()) / float2(size)),
                       uint2(depth.get_width() - 1, depth.get_height() - 1));
        dst.write(applyGrade(src.read(gid), depth.read(dg).r, gid, size, p), gid);
    }
    """

    /// Configures atmospheric fog density, horizon color, exposure, and time-of-day grade.
    func configure(density perMeter: Double, horizon: NSColor, exposure expVal: Double = 1.0, golden g: Double = 0, night n: Double = 0) {
        let c = horizon.usingColorSpace(.sRGB) ?? horizon
        let e = SIMD3<Float>(Float(c.redComponent), Float(c.greenComponent), Float(c.blueComponent))
        func lin(_ x: Float) -> Float { x <= 0.04045 ? x / 12.92 : powf((x + 0.055) / 1.055, 2.4) }
        lock.lock(); defer { lock.unlock() }
        // Keep a whisper of atmospheric aerial perspective even when user fog slider is 0.
        density = Float(max(0.0012, perMeter))
        exposure = Float(expVal)
        golden = Float(g)
        night = Float(n)
        colorEncoded = SIMD4(e, 1)
        colorLinear = SIMD4(lin(e.x), lin(e.y), lin(e.z), 1)
    }

    var isActive: Bool {
        lock.lock(); defer { lock.unlock() }
        return !failed
    }

    private func pipeline(_ device: MTLDevice, depthFormat: Bool) -> MTLComputePipelineState? {
        lock.lock(); defer { lock.unlock() }
        if let p = pipelines[depthFormat] { return p }
        guard !failed else { return nil }
        do {
            let lib = try device.makeLibrary(source: Self.source, options: nil)
            guard let fn = lib.makeFunction(name: depthFormat ? "fogDepth" : "fogFloat") else { failed = true; return nil }
            let p = try device.makeComputePipelineState(function: fn)
            pipelines[depthFormat] = p
            return p
        } catch {
            failed = true
            NSLog("Landscape Logics: post-process shader failed to compile: \(error)")
            return nil
        }
    }

    /// Runs as ARView's post-process. Always writes the target.
    func process(_ ctx: ARView.PostProcessContext) {
        let depthFmt = ctx.sourceDepthTexture.pixelFormat
        let isDepth = [.depth32Float, .depth16Unorm, .depth32Float_stencil8, .depth24Unorm_stencil8].contains(depthFmt)
        guard isActive, let pipe = pipeline(ctx.device, depthFormat: isDepth), let enc = ctx.commandBuffer.makeComputeCommandEncoder() else {
            Self.copy(ctx)
            return
        }
        let encodedTargets: Set<MTLPixelFormat> = [.bgra8Unorm, .rgba8Unorm, .bgr10a2Unorm, .rgb10a2Unorm]
        let isEncoded = encodedTargets.contains(ctx.targetColorTexture.pixelFormat)
        lock.lock()
        var params = Params(invProjection: ctx.projection.inverse,
                            color: colorLinear,
                            density: density,
                            exposure: exposure,
                            golden: golden,
                            night: night,
                            isEncodedTarget: isEncoded ? 1 : 0)
        lock.unlock()
        enc.setComputePipelineState(pipe)
        enc.setTexture(ctx.sourceColorTexture, index: 0)
        enc.setTexture(ctx.sourceDepthTexture, index: 1)
        enc.setTexture(ctx.targetColorTexture, index: 2)
        enc.setBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
        let w = 16, h = 16
        let groups = MTLSize(width: (ctx.targetColorTexture.width + w - 1) / w, height: (ctx.targetColorTexture.height + h - 1) / h, depth: 1)
        enc.dispatchThreadgroups(groups, threadsPerThreadgroup: MTLSize(width: w, height: h, depth: 1))
        enc.endEncoding()
    }

    private static func copy(_ ctx: ARView.PostProcessContext) {
        guard let blit = ctx.commandBuffer.makeBlitCommandEncoder() else { return }
        blit.copy(from: ctx.sourceColorTexture, to: ctx.targetColorTexture)
        blit.endEncoding()
    }
}

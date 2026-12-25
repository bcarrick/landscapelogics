// RealityKit's names on SceneKit, as far as the Mac's scene builders use them. RealityKit needs tvOS 26; SceneKit
// runs on every Apple TV this app supports.

import Metal
import SceneKit
import UIKit
import simd

// MARK: - Textures

final class TextureResource {
    enum Semantic { case color, normal, raw }
    enum MipmapsMode { case allocateAndGenerateAll }
    struct CreateOptions {
        var semantic: Semantic
        init(semantic: Semantic, mipmapsMode: MipmapsMode? = nil) { self.semantic = semantic }
    }

    /// A CGImage or an MTLTexture: both work as SceneKit material contents.
    let contents: Any
    private let image: CGImage?
    private lazy var alphaImage: CGImage? = image.flatMap(Self.luminanceAsAlpha)

    init(image: CGImage, options: CreateOptions) throws {
        self.image = image
        contents = image
    }
    init(from texture: LowLevelTexture) throws {
        image = nil
        contents = texture.texture
    }
    static func generate(from image: CGImage, options: CreateOptions) throws -> TextureResource { try TextureResource(image: image, options: options) }

    /// The image's brightness as opacity, for materials whose opacity comes from a gray texture.
    var opacityContents: Any { alphaImage ?? contents }

    private static func luminanceAsAlpha(_ image: CGImage) -> CGImage? {
        let w = image.width, h = image.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        for i in stride(from: 0, to: px.count, by: 4) {
            let v = px[i]
            px[i + 1] = v; px[i + 2] = v; px[i + 3] = v
        }
        return ctx.data.flatMap { data in
            data.copyMemory(from: px, byteCount: px.count)
            return ctx.makeImage()
        }
    }
}

final class LowLevelTexture {
    struct Descriptor {
        var pixelFormat: MTLPixelFormat
        var width: Int
        var height: Int
        var mipmapLevelCount: Int
        var textureUsage: MTLTextureUsage
    }
    let texture: MTLTexture
    init(descriptor d: Descriptor) throws {
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: d.pixelFormat, width: d.width, height: d.height, mipmapped: d.mipmapLevelCount > 1)
        t.mipmapLevelCount = d.mipmapLevelCount
        t.usage = d.textureUsage
        t.storageMode = .private
        guard let made = MTLCreateSystemDefaultDevice()?.makeTexture(descriptor: t) else { throw SceneRenderError.noTexture }
        texture = made
    }
    func replace(using buffer: MTLCommandBuffer) -> MTLTexture { texture }
}

public enum SceneRenderError: LocalizedError {
    case noTexture, noImage
    public var errorDescription: String? { "The 3D view couldn't be drawn on this Apple TV." }
}

// MARK: - Materials

enum MaterialParameters {
    struct Texture {
        struct Sampler {
            var repeats = false
            var anisotropy = 1
            init() {}
            init(_ d: MTLSamplerDescriptor) {
                repeats = d.sAddressMode == .repeat
                anisotropy = d.maxAnisotropy
            }
        }
        var resource: TextureResource
        var sampler: Sampler
        init(_ resource: TextureResource, sampler: Sampler = Sampler()) { self.resource = resource; self.sampler = sampler }
    }
}

struct TextureTransform {
    var offset: SIMD2<Float> = .zero
    var scale: SIMD2<Float> = [1, 1]
    var rotation: Float = 0
    /// Texture v runs up in the Mac's meshes and down in SceneKit, so the transform is applied between two flips.
    var matrix: SCNMatrix4 {
        let c = cos(rotation), s = sin(rotation)
        let flip = simd_float4x4(columns: ([1, 0, 0, 0], [0, -1, 0, 0], [0, 0, 1, 0], [0, 1, 0, 1]))
        let own = simd_float4x4(columns: ([c * scale.x, s * scale.x, 0, 0], [-s * scale.y, c * scale.y, 0, 0], [0, 0, 1, 0], [offset.x, offset.y, 0, 1]))
        return SCNMatrix4(flip * own * flip)
    }
}

enum FaceCulling { case back, none }

struct SheenParameter { var tint: UIColor; init(tint: UIColor) { self.tint = tint } }

struct ColorParameter {
    var tint: UIColor
    var texture: MaterialParameters.Texture?
    init(tint: UIColor = .white, texture: MaterialParameters.Texture? = nil) { self.tint = tint; self.texture = texture }
}

struct ScalarParameter: ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral {
    init(integerLiteral: Int) { scale = Float(integerLiteral) }
    var scale: Float
    var texture: MaterialParameters.Texture?
    init(floatLiteral: Float) { scale = floatLiteral }
    init(scale: Float = 1, texture: MaterialParameters.Texture? = nil) { self.scale = scale; self.texture = texture }
}

enum BlendingMode {
    case opaque
    case transparent(opacity: ScalarParameter)
}

/// SceneKit's version of a material, made once and shared by every copy that hasn't changed since.
final class MaterialBox { var made: SCNMaterial? }

protocol Material {
    var box: MaterialBox { get }
    func makeSceneMaterial() -> SCNMaterial
}

extension Material {
    var sceneMaterial: SCNMaterial {
        if let m = box.made { return m }
        let m = makeSceneMaterial()
        box.made = m
        return m
    }
}

private func fill(_ p: SCNMaterialProperty, _ t: MaterialParameters.Texture, _ transform: SCNMatrix4, contents: Any? = nil) {
    p.contents = contents ?? t.resource.contents
    p.wrapS = t.sampler.repeats ? .repeat : .clamp
    p.wrapT = t.sampler.repeats ? .repeat : .clamp
    p.maxAnisotropy = CGFloat(max(1, t.sampler.anisotropy))
    p.mipFilter = .linear
    p.contentsTransform = transform
}

private func applyBlending(_ blending: BlendingMode, to m: SCNMaterial, transform: SCNMatrix4, hasThreshold: Bool) {
    guard case .transparent(let opacity) = blending else { return }
    m.blendMode = .alpha
    m.transparency = CGFloat(opacity.scale)
    m.writesToDepthBuffer = hasThreshold
    if let t = opacity.texture {
        m.transparencyMode = .aOne
        fill(m.transparent, t, transform, contents: t.resource.opacityContents)
    }
}

/// Leaf and flower cards: drop the pixels outside the leaf instead of blending them.
private let cutout = "#pragma body\nif (_surface.diffuse.a < 0.5) { discard_fragment(); }\n_surface.diffuse.rgb /= max(_surface.diffuse.a, 0.001);\n_surface.diffuse.a = 1.0;"

struct PhysicallyBasedMaterial: Material {
    struct NormalParameter { var texture: MaterialParameters.Texture? }
    struct EmissiveParameter { var color: UIColor = .black }

    private(set) var box = MaterialBox()
    var baseColor = ColorParameter() { didSet { box = MaterialBox() } }
    var roughness: ScalarParameter = 0.8 { didSet { box = MaterialBox() } }
    var metallic: ScalarParameter = 0 { didSet { box = MaterialBox() } }
    var normal = NormalParameter() { didSet { box = MaterialBox() } }
    var clearcoat: ScalarParameter = 0 { didSet { box = MaterialBox() } }
    var clearcoatRoughness: ScalarParameter = 0 { didSet { box = MaterialBox() } }
    var emissiveColor = EmissiveParameter() { didSet { box = MaterialBox() } }
    var emissiveIntensity: Float = 1 { didSet { box = MaterialBox() } }
    var blending: BlendingMode = .opaque { didSet { box = MaterialBox() } }
    /// Soft cloth and petal sheen; SceneKit has no such term, so it's kept but not drawn.
    var sheen: SheenParameter?
    var opacityThreshold: Float? { didSet { box = MaterialBox() } }
    var faceCulling: FaceCulling = .back { didSet { box = MaterialBox() } }
    var textureCoordinateTransform = TextureTransform() { didSet { box = MaterialBox() } }

    func makeSceneMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        let transform = textureCoordinateTransform.matrix
        if let t = baseColor.texture {
            fill(m.diffuse, t, transform)
            m.multiply.contents = baseColor.tint.withAlphaComponent(1)
        } else {
            m.diffuse.contents = baseColor.tint.withAlphaComponent(1)
        }
        if let t = roughness.texture { fill(m.roughness, t, transform) } else { m.roughness.contents = NSNumber(value: roughness.scale) }
        m.metalness.contents = NSNumber(value: metallic.scale)
        if let t = normal.texture { fill(m.normal, t, transform) }
        if clearcoat.scale > 0 {
            m.clearCoat.contents = NSNumber(value: clearcoat.scale)
            m.clearCoatRoughness.contents = NSNumber(value: clearcoatRoughness.scale)
        }
        if emissiveColor.color != .black {
            m.emission.contents = emissiveColor.color
            m.emission.intensity = CGFloat(emissiveIntensity)
        }
        m.isDoubleSided = faceCulling == .none
        let cuts = (opacityThreshold ?? 0) >= 0.3
        if cuts { m.shaderModifiers = [.surface: cutout] }
        applyBlending(blending, to: m, transform: transform, hasThreshold: cuts)
        return m
    }
}

struct UnlitMaterial: Material {
    private(set) var box = MaterialBox()
    var color = ColorParameter() { didSet { box = MaterialBox() } }
    var blending: BlendingMode = .opaque { didSet { box = MaterialBox() } }
    var faceCulling: FaceCulling = .back { didSet { box = MaterialBox() } }
    var textureCoordinateTransform = TextureTransform() { didSet { box = MaterialBox() } }
    init(color: UIColor = .white) { self.color = ColorParameter(tint: color) }

    func makeSceneMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        let transform = textureCoordinateTransform.matrix
        if let t = color.texture { fill(m.diffuse, t, transform) } else { m.diffuse.contents = color.tint }
        m.isDoubleSided = faceCulling == .none
        applyBlending(blending, to: m, transform: transform, hasThreshold: false)
        return m
    }
}

// MARK: - Meshes

struct BoundingBox {
    var min: SIMD3<Float>
    var max: SIMD3<Float>
    var center: SIMD3<Float> { (min + max) / 2 }
    var extents: SIMD3<Float> { max - min }
}

enum MeshBuffers {
    struct Positions { var values: [SIMD3<Float>]; init(_ v: [SIMD3<Float>]) { values = v } }
    struct Normals { var values: [SIMD3<Float>]; init(_ v: [SIMD3<Float>]) { values = v } }
    struct TextureCoordinates { var values: [SIMD2<Float>]; init(_ v: [SIMD2<Float>]) { values = v } }
}

struct MeshDescriptor {
    enum Primitives { case triangles([UInt32]) }
    enum Materials { case allFaces(UInt32) }
    var name = ""
    var positions = MeshBuffers.Positions([])
    var normals: MeshBuffers.Normals?
    var textureCoordinates: MeshBuffers.TextureCoordinates?
    var primitives: Primitives?
    var materials: Materials = .allFaces(0)
    init(name: String = "") { self.name = name }
}

final class MeshResource {
    private let base: SCNGeometry
    /// Material index for each geometry element.
    private let slots: [Int]
    /// One geometry per set of materials, so repeated plants and furniture share it.
    private var shared: [(boxes: [MaterialBox], geometry: SCNGeometry)] = []

    init(_ geometry: SCNGeometry, slots: [Int] = [0]) { base = geometry; self.slots = slots }

    func geometry(_ materials: [any Material]) -> SCNGeometry {
        let boxes = materials.map(\.box)
        if let hit = shared.last(where: { $0.boxes.count == boxes.count && zip($0.boxes, boxes).allSatisfy { $0 === $1 } }) { return hit.geometry }
        guard let g = base.copy() as? SCNGeometry else { return base }
        g.materials = materials.isEmpty ? [] : slots.map { materials[min($0, materials.count - 1)].sceneMaterial }
        shared.append((boxes, g))
        if shared.count > 24 { shared.removeFirst() }
        return g
    }

    var bounds: BoundingBox {
        let b = base.boundingBox
        return BoundingBox(min: SIMD3(b.min), max: SIMD3(b.max))
    }

    static func generate(from parts: [MeshDescriptor]) throws -> MeshResource {
        var p: [SIMD3<Float>] = [], n: [SIMD3<Float>] = [], uv: [SIMD2<Float>] = []
        var elements: [SCNGeometryElement] = [], slots: [Int] = []
        for d in parts {
            guard case .triangles(let idx)? = d.primitives, !idx.isEmpty else { continue }
            let offset = UInt32(p.count), count = d.positions.values.count
            p += d.positions.values
            n += d.normals.map(\.values) ?? Array(repeating: [0, 1, 0], count: count)
            // Texture v runs the other way in SceneKit.
            uv += d.textureCoordinates.map { $0.values.map { SIMD2($0.x, 1 - $0.y) } } ?? Array(repeating: .zero, count: count)
            elements.append(SCNGeometryElement(indices: idx.map { $0 + offset }, primitiveType: .triangles))
            if case .allFaces(let i) = d.materials { slots.append(Int(i)) }
        }
        guard !elements.isEmpty, p.count == n.count, p.count == uv.count else { throw SceneRenderError.noImage }
        func source(_ v: [SIMD3<Float>], _ s: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(data: v.withUnsafeBytes { Data($0) }, semantic: s, vectorCount: v.count, usesFloatComponents: true, componentsPerVector: 3,
                              bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<SIMD3<Float>>.stride)
        }
        let tex = SCNGeometrySource(data: uv.withUnsafeBytes { Data($0) }, semantic: .texcoord, vectorCount: uv.count, usesFloatComponents: true,
                                    componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 0, dataStride: MemoryLayout<SIMD2<Float>>.stride)
        return MeshResource(SCNGeometry(sources: [source(p, .vertex), source(n, .normal), tex], elements: elements), slots: slots)
    }

    static func generateBox(size: SIMD3<Float>, cornerRadius: Float = 0) -> MeshResource {
        MeshResource(SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: CGFloat(cornerRadius)))
    }
    static func generateSphere(radius: Float) -> MeshResource {
        let s = SCNSphere(radius: CGFloat(radius))
        s.segmentCount = radius < 0.1 ? 10 : 28
        return MeshResource(s)
    }
    static func generateCylinder(height: Float, radius: Float) -> MeshResource { MeshResource(SCNCylinder(radius: CGFloat(radius), height: CGFloat(height)), slots: [0, 0, 0]) }
    static func generateCone(height: Float, radius: Float) -> MeshResource { MeshResource(SCNCone(topRadius: 0, bottomRadius: CGFloat(radius), height: CGFloat(height)), slots: [0, 0]) }
    /// A level plane facing up.
    static func generatePlane(width: Float, depth: Float) -> MeshResource {
        var d = MeshDescriptor()
        let x = width / 2, z = depth / 2
        d.positions = .init([[-x, 0, z], [x, 0, z], [x, 0, -z], [-x, 0, -z]])
        d.normals = .init(Array(repeating: [0, 1, 0], count: 4))
        d.textureCoordinates = .init([[0, 0], [1, 0], [1, 1], [0, 1]])
        d.primitives = .triangles([0, 1, 2, 0, 2, 3])
        return (try? generate(from: [d])) ?? generateBox(size: [width, 0.001, depth])
    }
    /// An upright plane facing +z.
    static func generatePlane(width: Float, height: Float, cornerRadius: Float = 0) -> MeshResource {
        let p = SCNPlane(width: CGFloat(width), height: CGFloat(height))
        p.cornerRadius = CGFloat(cornerRadius)
        return MeshResource(p)
    }
    static func generateText(_ text: String, extrusionDepth: Float, font: UIFont, alignment: CTTextAlignment) -> MeshResource {
        // SceneKit loses detail in very small type, so the letters are cut large and scaled into place.
        let k: CGFloat = 60
        let t = SCNText(string: text, extrusionDepth: 0)
        t.font = font.withSize(font.pointSize * k)
        t.flatness = 0.4
        t.alignmentMode = CATextLayerAlignmentMode.center.rawValue
        t.containerFrame = CGRect(x: -900, y: -200, width: 1800, height: 400)
        t.isWrapped = true
        guard let v = t.sources(for: .vertex).first, !t.elements.isEmpty else { return MeshResource(t) }
        var points: [SCNVector3] = []
        v.data.withUnsafeBytes { raw in
            for i in 0..<v.vectorCount {
                let o = v.dataOffset + i * v.dataStride
                func f(_ j: Int) -> Float { raw.loadUnaligned(fromByteOffset: o + j * 4, as: Float.self) / Float(k) }
                points.append(SCNVector3(f(0), f(1), f(2)))
            }
        }
        return MeshResource(SCNGeometry(sources: [SCNGeometrySource(vertices: points)] + t.sources(for: .normal), elements: t.elements), slots: t.elements.map { _ in 0 })
    }
}

// MARK: - Entities

protocol Component {}

struct GroundingShadowComponent: Component { var castsShadow: Bool; var receivesShadow = true }
struct BillboardComponent: Component {}
struct ModelComponent: Component { var mesh: MeshResource; var materials: [any Material] }

struct ComponentSet {
    fileprivate unowned let owner: Entity
    func set(_ c: any Component) { owner.store(c) }
    subscript<C: Component>(_ type: C.Type) -> C? {
        get { owner.stored[ObjectIdentifier(type)] as? C }
        nonmutating set { if let newValue { owner.store(newValue) } else { owner.stored[ObjectIdentifier(type)] = nil } }
    }
}

struct EntityAnimation {
    var key: String
    var player: SCNAnimationPlayer
    func `repeat`() -> EntityAnimation { player.animation.repeatCount = .infinity; return self }
}

class Entity {
    let node: SCNNode
    private(set) weak var parent: Entity?
    fileprivate var kids: [Entity] = []
    fileprivate var stored: [ObjectIdentifier: any Component] = [:]

    init() { node = SCNNode() }
    fileprivate init(node: SCNNode) { self.node = node }

    var name: String { get { node.name ?? "" } set { node.name = newValue } }
    var position: SIMD3<Float> { get { node.simdPosition } set { node.simdPosition = newValue } }
    var orientation: simd_quatf { get { node.simdOrientation } set { node.simdOrientation = newValue } }
    var scale: SIMD3<Float> { get { node.simdScale } set { node.simdScale = newValue } }
    var components: ComponentSet { get { ComponentSet(owner: self) } set {} }

    struct Children: Sequence {
        fileprivate unowned let owner: Entity
        var isEmpty: Bool { owner.kids.isEmpty }
        var count: Int { owner.kids.count }
        func makeIterator() -> IndexingIterator<[Entity]> { owner.kids.makeIterator() }
        func removeAll() { for k in owner.kids { k.removeFromParent() } }
    }
    var children: Children { get { Children(owner: self) } set {} }

    func addChild(_ e: Entity) {
        e.removeFromParent()
        e.parent = self
        kids.append(e)
        node.addChildNode(e.node)
    }
    func removeFromParent() {
        parent?.kids.removeAll { $0 === self }
        parent = nil
        node.removeFromParentNode()
    }
    func look(at target: SIMD3<Float>, from eye: SIMD3<Float>, relativeTo: Entity?) {
        node.simdPosition = eye
        let d = simd_normalize(target - eye)
        node.simdLook(at: target, up: abs(d.y) > 0.99 ? [0, 0, -1] : [0, 1, 0], localFront: [0, 0, -1])
    }

    fileprivate func store(_ c: any Component) {
        stored[ObjectIdentifier(type(of: c))] = c
        if let s = c as? GroundingShadowComponent { node.castsShadow = s.castsShadow }
        if c is BillboardComponent { node.constraints = [SCNBillboardConstraint()] }
        if let m = c as? ModelComponent { node.geometry = m.mesh.geometry(m.materials) }
    }

    func visualBounds(relativeTo: Entity?) -> BoundingBox {
        var lo = SIMD3<Float>(repeating: .infinity), hi = SIMD3<Float>(repeating: -.infinity)
        func visit(_ n: SCNNode, _ parent: simd_float4x4) {
            let m = parent * n.simdTransform
            if let g = n.geometry {
                let (a, b) = g.boundingBox
                for i in 0..<8 {
                    let c = SIMD4<Float>(i & 1 == 0 ? a.x : b.x, i & 2 == 0 ? a.y : b.y, i & 4 == 0 ? a.z : b.z, 1)
                    let w = m * c
                    lo = simd_min(lo, [w.x, w.y, w.z]); hi = simd_max(hi, [w.x, w.y, w.z])
                }
            }
            n.childNodes.forEach { visit($0, m) }
        }
        visit(node, matrix_identity_float4x4)
        return lo.x.isFinite ? BoundingBox(min: lo, max: hi) : BoundingBox(min: .zero, max: .zero)
    }

    // Imported USDZ models keep SceneKit's own node tree under one entity.
    func clone(recursive: Bool) -> Entity { Entity(node: node.clone()) }
    static func load(contentsOf url: URL) throws -> Entity {
        let scene = try SCNScene(url: url, options: [.convertUnitsToMeters: 1, .convertToYUp: true])
        let root = SCNNode()
        for n in scene.rootNode.childNodes { root.addChildNode(n) }
        return Entity(node: root)
    }
    var availableAnimations: [EntityAnimation] {
        var found: [EntityAnimation] = []
        node.enumerateHierarchy { n, _ in
            for k in n.animationKeys { if let p = n.animationPlayer(forKey: k) { found.append(EntityAnimation(key: k, player: p)) } }
        }
        return found
    }
    func playAnimation(_ a: EntityAnimation) { a.player.play() }
}

final class ModelEntity: Entity {
    init(mesh: MeshResource, materials: [any Material]) {
        super.init()
        store(ModelComponent(mesh: mesh, materials: materials))
        // Only objects that say so cast shadows, as in RealityKit.
        node.castsShadow = false
    }
}

struct LightProperties {
    fileprivate unowned let light: SCNLight
    /// The Mac's intensities are photometric; SceneKit treats 1,000 as a normally lit scene.
    fileprivate let unit: Float
    var color: UIColor { get { light.color as? UIColor ?? .white } nonmutating set { light.color = newValue } }
    var intensity: Float { get { Float(light.intensity) / unit } nonmutating set { light.intensity = CGFloat(newValue * unit) } }
    var attenuationRadius: Float {
        get { Float(light.attenuationEndDistance) }
        nonmutating set { light.attenuationStartDistance = 0; light.attenuationEndDistance = CGFloat(newValue) }
    }
    var innerAngleInDegrees: Float { get { Float(light.spotInnerAngle) } nonmutating set { light.spotInnerAngle = CGFloat(newValue) } }
    var outerAngleInDegrees: Float { get { Float(light.spotOuterAngle) } nonmutating set { light.spotOuterAngle = CGFloat(newValue) } }
}

class LightEntity: Entity {
    private let source = SCNLight()
    private let unit: Float
    init(_ type: SCNLight.LightType, unit: Float) {
        self.unit = unit
        super.init()
        source.type = type
        node.light = source
    }
    var sceneLight: SCNLight { source }
    var light: LightProperties { get { LightProperties(light: source, unit: unit) } set {} }
}

struct DirectionalLightComponent { struct Shadow { var maximumDistance: Float; var depthBias: Float } }

final class DirectionalLight: LightEntity {
    init() { super.init(.directional, unit: 0.36) }
    var shadow: DirectionalLightComponent.Shadow? {
        didSet {
            guard let shadow else { sceneLight.castsShadow = false; return }
            sceneLight.castsShadow = true
            sceneLight.shadowMode = .forward
            sceneLight.shadowMapSize = CGSize(width: 4096, height: 4096)
            sceneLight.shadowCascadeCount = 3
            sceneLight.maximumShadowDistance = CGFloat(shadow.maximumDistance)
            sceneLight.shadowSampleCount = 8
            sceneLight.shadowRadius = 2.5
            sceneLight.shadowBias = 2
            sceneLight.shadowColor = UIColor(white: 0, alpha: 0.72)
            sceneLight.automaticallyAdjustsShadowProjection = true
        }
    }
}
final class SpotLight: LightEntity { init() { super.init(.spot, unit: 0.05) } }
final class PointLight: LightEntity { init() { super.init(.omni, unit: 0.035) } }

final class EnvironmentResource {
    let image: CGImage
    init(equirectangular image: CGImage) async throws { self.image = image }
}

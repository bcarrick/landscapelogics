import Foundation

public struct ImportedModel: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var usdz: Data
    public var size: [Double]

    public init(name: String, usdz: Data, size: [Double]) {
        id = uid("model")
        self.name = name
        self.usdz = usdz
        self.size = size
    }
}

public struct ImportedMaterial: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var albedo: Data
    public var normal: Data?
    public var roughness: Data?
    public var displacement: Data?
    public var displacementHeight: Double?
    public var tileSize: Double
    public var swatch: String

    public init(name: String, albedo: Data, normal: Data?, roughness: Data?, tileSize: Double, swatch: String) {
        id = uid("material")
        self.name = name
        self.albedo = albedo
        self.normal = normal
        self.roughness = roughness
        self.tileSize = tileSize
        self.swatch = swatch
    }
}

extension ItemDef {
    public static func imported(_ model: ImportedModel) -> ItemDef {
        let size = model.size.count == 3 ? [model.size[0], model.size[2], model.size[1]] : [1, 1, 1]
        return ItemDef(id: model.id, name: model.name, category: "imported", size: size)
    }
}

public enum LandscapeLogicsResources {
    public static var pathTraceScript: URL? {
        Bundle.main.url(forResource: "path_trace", withExtension: "py")
            ?? Bundle.module.url(forResource: "Resources/path_trace", withExtension: "py")
    }
}

public struct ImportedSky: Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var image: Data

    public init(name: String, image: Data) {
        id = uid("sky")
        self.name = name
        self.image = image
    }
}

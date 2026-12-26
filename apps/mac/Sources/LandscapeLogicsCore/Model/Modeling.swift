import Foundation

public enum SolidPrimitive: String, Codable, CaseIterable, Sendable {
    case extrusion, box, cylinder, sphere, cone
}

public struct SurfaceDecal: Codable, Equatable, Sendable {
    public var image: Data
    public var opacity: Double = 1
    public var lift: Double = 0.012
    public init(image: Data) { self.image = image }
}

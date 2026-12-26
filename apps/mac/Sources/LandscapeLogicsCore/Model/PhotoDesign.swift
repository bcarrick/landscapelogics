import Foundation

public struct PhotoDesign: Codable, Equatable, Sendable {
    public var name: String
    public var image: Data
    public var overlays: [PhotoOverlay] = []

    public init(name: String, image: Data) {
        self.name = name
        self.image = image
    }
}

public struct PhotoOverlay: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var image: Data
    /// Position and width as fractions of the background image. Origin is top left.
    public var x: Double = 0.5
    public var y: Double = 0.65
    public var width: Double = 0.24
    public var opacity: Double = 1
    public var angle: Double = 0

    public init(name: String, image: Data) {
        id = uid("overlay")
        self.name = name
        self.image = image
    }
}

import Foundation

public struct PresentationProjection: Equatable, Sendable {
    public let title: String
    public let subtitle: String
    public let clientName: String

    public static func clientFacing(projectName: String, address: String, clientName: String) -> PresentationProjection {
        PresentationProjection(title: projectName, subtitle: address, clientName: clientName)
    }

    public var visibleText: String { [title, subtitle, clientName].filter { !$0.isEmpty }.joined(separator: " ") }
}

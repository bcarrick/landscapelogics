// A site visit's sorted walk and talk notes, each line beside the numbered photos it talks about.

import Foundation
import GroundworkCore

public struct VisitPhoto: Identifiable, Equatable, Sendable {
    /// From 1, in the order taken, as the brief names them.
    public var number: Int
    public var id: String
}

public struct VisitBrief: Equatable, Sendable {
    public var sections: [VisitNotes.Section]
    public var photos: [VisitPhoto]
    public var reviewedAt: Date?

    public init(text: String, photoIDs: [String], reviewedAt: Date? = nil) {
        sections = VisitNotes.parse(text)
        photos = photoIDs.enumerated().map { VisitPhoto(number: $0.offset + 1, id: $0.element) }
        self.reviewedAt = reviewedAt
    }

    /// The photos a line names, skipping numbers the visit doesn't have.
    public func photos(for line: VisitNotes.Line) -> [VisitPhoto] {
        line.photos.compactMap { n in n >= 1 && n <= photos.count ? photos[n - 1] : nil }
    }

    /// Lines that mention a photo, for the other direction: focusing a photo lights up its notes.
    public func lines(for photo: VisitPhoto) -> [VisitNotes.Line] { sections.flatMap(\.lines).filter { $0.photos.contains(photo.number) } }
}

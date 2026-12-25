// Presentation Mode: what a homeowner on the couch may see. Every screen asks this one type, so nothing internal
// depends on a view remembering to hide it.

import Foundation
import GroundworkCore

public struct ClientView: Equatable, Sendable {
    /// On while a homeowner is watching.
    public var isPresenting: Bool
    /// Whether prices are shown while presenting. The proposal link's own setting wins when it hides them.
    public var showsPrices: Bool

    public init(isPresenting: Bool, showsPrices: Bool = true) { self.isPresenting = isPresenting; self.showsPrices = showsPrices }

    public var showsPipeline: Bool { !isPresenting }
    public var showsInternalNotes: Bool { !isPresenting }
    public var showsUnitPrices: Bool { !isPresenting }
    public var showsAccount: Bool { !isPresenting }
    public func showsTotals(share: HomeownerShare?) -> Bool { !isPresenting || (showsPrices && (share?.showPrices ?? true)) }

    /// Only this property's options while presenting, never another client's work.
    public func projects(_ all: [ProjectCard], current: ProjectCard?) -> [ProjectCard] {
        guard isPresenting else { return all }
        guard let current else { return [] }
        return all.filter { $0.id == current.id || (!current.clientID.isEmpty && $0.clientID == current.clientID) }
    }

    /// The designer's own headings stay off the screen; what the homeowner said and what was measured stays.
    public func sections(_ all: [VisitNotes.Section]) -> [VisitNotes.Section] {
        guard isPresenting else { return all }
        let open: Set<String> = ["Client wishes", "Keep as is", "Measurements"]
        return all.filter { open.contains($0.heading) }
    }

    /// Estimate lines without what each unit costs.
    public func categories(_ all: [ProposalCategory]) -> [ProposalCategory] {
        guard isPresenting else { return all }
        return all.map { c in
            var c = c
            c.lines = c.lines.map { var l = $0; l.unitPrice = 0; return l }
            return c
        }
    }

    public func feedback(_ all: [ShareFeedback]) -> [ShareFeedback] { all }
}

import Foundation
import Testing
@testable import LandscapeLogicsCore

/// The same cases as the web app's tests/unit/visitNotes.test.ts.
@Suite struct VisitNotesTests {
    static let brief = """
    Client wishes
    - Patio off the back door, big enough for a table for 8 (Photo 2)
    - Low-maintenance beds along the fence

    Problems on site
    - Water pools by the downspout after rain (Photos 3 and 4)
    - Dying arborvitae on the north side, photo #5

    Keep as is
    - The Japanese maple

    Measurements
    - Back yard about 40 x 60 ft (Photo 1)
    - Photo 2 - 12 ft from the door to the lawn edge

    Open questions
    - Budget for lighting?
    """

    @Test func sortsTheBriefUnderItsHeadingsWithPhotos() {
        let s = VisitNotes.parse(Self.brief)
        #expect(s.map(\.heading) == ["Client wishes", "Problems on site", "Keep as is", "Measurements", "Open questions"])
        #expect(s[0].lines[0] == VisitNotes.Line(text: "Patio off the back door, big enough for a table for 8 (Photo 2)", photos: [2]))
        #expect(s[0].lines[1].photos.isEmpty)
        #expect(s[1].lines.map(\.photos) == [[3, 4], [5]])
        #expect(s[3].lines.map(\.photos) == [[1], [2]])
        #expect(s[4].lines[0].text == "Budget for lighting?")
    }

    @Test func readsMarkedHeadingsAndLinesBeforeAnyHeading() {
        let s = VisitNotes.parse("Walked the yard with the client.\n\n**Client wishes:**\n* Fire pit\n## Measurements\n1. 20 ft run\nCLIENT WISHES\n- Shade tree")
        #expect(s.map(\.heading) == ["", "Client wishes", "Measurements"])
        #expect(s[0].lines[0].text == "Walked the yard with the client.")
        #expect(s[1].lines.map(\.text) == ["Fire pit", "Shade tree"])
        #expect(s[2].lines[0].text == "20 ft run")
        #expect(VisitNotes.parse("Client wishes\n\nMeasurements\n- 10 ft").map(\.heading) == ["Measurements"])
        #expect(VisitNotes.parse("").isEmpty)
    }

    @Test func findsPhotoNumbers() {
        #expect(VisitNotes.photoNumbers("see Photo 3") == [3])
        #expect(VisitNotes.photoNumbers("photos 2, 3 & 5") == [2, 3, 5])
        #expect(VisitNotes.photoNumbers("(photos 1-3) and Photo 1") == [1, 2, 3])
        #expect(VisitNotes.photoNumbers("Photos 4 to 6") == [4, 5, 6])
        #expect(VisitNotes.photoNumbers("photography studio, 3 beds").isEmpty)
        #expect(VisitNotes.photoNumbers("Photo 0").isEmpty)
    }

    @Test func photoNumberFindsTheImportedPhotoInVisitOrder() {
        let origin = FieldVisitOrigin(visitId: "v1", revision: 1, packageId: "pkg", photoIds: ["p-a", "p-b", "p-c"],
                                      linkedProjectId: "", importedAt: 0)
        #expect(VisitNotes.photoID(forNumber: 1, origin: origin) == "p-a")
        #expect(VisitNotes.photoID(forNumber: 3, origin: origin) == "p-c")
        #expect(VisitNotes.photoID(forNumber: 4, origin: origin) == nil)
        #expect(VisitNotes.photoID(forNumber: 0, origin: origin) == nil)
        #expect(VisitNotes.photoID(forNumber: 1, origin: nil) == nil)
    }

    @Test func sourcesAndMerge() {
        func origin(_ linked: String) -> FieldVisitOrigin {
            FieldVisitOrigin(visitId: "v1", revision: 1, packageId: "pkg", linkedProjectId: linked, importedAt: 0)
        }
        #expect(VisitNotes.sources(projectID: "p1", fieldVisit: nil) == [.init(projectID: "p1")])
        #expect(VisitNotes.sources(projectID: "fv-1", fieldVisit: origin("crm-9")) == [.init(projectID: "fv-1"), .init(projectID: "crm-9", visitID: "v1")])
        #expect(VisitNotes.sources(projectID: "fv-1", fieldVisit: origin("")) == [.init(projectID: "fv-1")])
        #expect(VisitNotes.sources(projectID: "crm-9", fieldVisit: origin("crm-9")) == [.init(projectID: "crm-9")])

        func s(_ id: String, _ visit: String, _ t: TimeInterval?) -> FieldSummary {
            FieldSummary(id: id, text: id, visitId: visit, reviewedAt: t.map(Date.init(timeIntervalSince1970:)))
        }
        let merged = VisitNotes.merge([
            (VisitNotes.Source(projectID: "fv-1"), [s("own", "v1", 10), s("copied", "v1", 20)]),
            (VisitNotes.Source(projectID: "crm-9", visitID: "v1"), [s("linked-new", "v1", 30), s("other-visit", "v2", 40), s("pending", "v1", nil), s("copied", "v1", 25)]),
        ])
        #expect(merged.map(\.id) == ["linked-new", "copied", "own", "pending"])
        #expect(merged[1].reviewedAt == Date(timeIntervalSince1970: 25))
    }
}

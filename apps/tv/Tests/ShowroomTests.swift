import Foundation
import GroundworkCore
@testable import ShowroomKit
import Testing

@Suite struct ShowroomTests {
    // MARK: Proposals

    @Test func totalsDepositAndMonthly() {
        let t = ProposalTotals(work: 10_000, addOns: [ProposalAddOn(label: "Lights", price: 2_000, included: true), ProposalAddOn(label: "Spa", price: 9_000, included: false)], depositPercent: 30)
        #expect(t.grand == 12_000 && t.deposit == 3_600 && t.balance == 8_400)
        #expect(t.monthly(apr: 0, months: 12) == 1_000 && t.monthly(apr: 5, months: 0) == nil)
        #expect(abs((t.monthly(apr: 12, months: 12) ?? 0) - 1066.19) < 0.01)
        #expect(ProposalTotals(work: 100, addOns: [], depositPercent: 400).deposit == 100)
    }

    @Test func aSheetMatchesTheMacEstimate() throws {
        let p = try sample(), sheet = ProposalSheet(p), lines = SmartData.estimate(p, site: SiteModel(p))
        #expect(!sheet.categories.isEmpty)
        #expect(sheet.categories.reduce(0) { $0 + $1.lines.count } == lines.count)
        #expect(abs(sheet.categories.reduce(0) { $0 + $1.total } - lines.reduce(0) { $0 + $1.total }) < 0.01)
        #expect(Set(sheet.categories.map(\.name)).count == sheet.categories.count)
    }

    @Test func optionsCompareAndOrder() throws {
        var a = try sample(), b = try sample()
        a.id = "a"; b.id = "b"
        a.objects.removeAll { if case .plant = $0 { true } else { false } }
        var crm = ProjectCRM(); crm.otherFields["optionTier"] = .string("good"); a.crm = crm
        crm.otherFields["optionTier"] = .string("best"); b.crm = crm
        let x = ProposalSheet(a), y = ProposalSheet(b)
        #expect(ProposalSheet.ordered([y, x]).map(\.projectID) == ["a", "b"])
        #expect(x.plantCount == 0 && y.plantCount > 0)
        let c = ProposalComparison(x, y)
        #expect(abs(abs(c.difference) - abs(y.totals.grand - x.totals.grand)) < 0.01)
    }

    // MARK: Brief and photos

    @Test func briefLinesFindTheirNumberedPhotos() throws {
        let b = VisitBrief(text: "Client wishes\n- Bigger patio (photos 1 and 3)\n- Shade by the door\nProblems on site\n- Water sits here, photo 2\n- Bad number, photo 9", photoIDs: ["x", "y", "z"])
        #expect(b.sections.map(\.heading) == ["Client wishes", "Problems on site"])
        #expect(b.photos.map(\.number) == [1, 2, 3])
        #expect(b.photos(for: b.sections[0].lines[0]).map(\.id) == ["x", "z"])
        #expect(b.photos(for: b.sections[0].lines[1]).isEmpty && b.photos(for: b.sections[1].lines[1]).isEmpty)
        #expect(b.lines(for: b.photos[1]).count == 1)
    }

    @Test func aRealVisitPackageKeepsItsPhotoOrder() throws {
        let pack = try FieldVisits.extractPackage(fromPackage: Data(contentsOf: fixtures.appendingPathComponent("field-visit-ios.zip")))
        let b = VisitBrief(text: "", photoIDs: pack.photoIds)
        #expect(!b.photos.isEmpty && b.photos.map(\.id) == pack.photoIds && b.photos.first?.number == 1)
    }

    // MARK: Presentation Mode

    @Test func presentingHidesTheOffice() {
        let office = ClientView(isPresenting: false), couch = ClientView(isPresenting: true)
        #expect(office.showsPipeline && office.showsInternalNotes && office.showsUnitPrices && office.showsAccount)
        #expect(!couch.showsPipeline && !couch.showsInternalNotes && !couch.showsUnitPrices && !couch.showsAccount)
        let brief = VisitBrief(text: "Client wishes\n- Patio\nProblems on site\n- Drainage\nMeasurements\n- 20 ft\nOpen questions\n- Budget?\nMy margin notes:\n- 40 percent", photoIDs: [])
        #expect(couch.sections(brief.sections).map(\.heading) == ["Client wishes", "Measurements"])
        #expect(office.sections(brief.sections).count == brief.sections.count)
        let lines = [ProposalCategory(name: "Paving", lines: [.init(id: "p", label: "Pavers", quantity: 10, unit: "sq ft", unitPrice: 22, total: 220)])]
        #expect(couch.categories(lines)[0].lines[0].unitPrice == 0 && couch.categories(lines)[0].total == 220)
        #expect(!ClientView(isPresenting: true, showsPrices: false).showsTotals(share: nil) && couch.showsTotals(share: nil))
    }

    @Test func presentingNeverListsAnotherClient() {
        func card(_ id: String, _ client: String) -> ProjectCard { var c = ProjectCard(id: id, name: id, modified: 0); c.clientID = client; return c }
        let all = [card("a", "1"), card("b", "1"), card("c", "2"), card("d", ""), card("e", "")]
        let couch = ClientView(isPresenting: true)
        #expect(couch.projects(all, current: all[0]).map(\.id) == ["a", "b"])
        #expect(couch.projects(all, current: all[3]).map(\.id) == ["d"] && couch.projects(all, current: nil).isEmpty)
    }

    // MARK: Catalog

    @Test func theCatalogIsTheRealOne() {
        #expect(CatalogBook.entries.values.reduce(0) { $0 + $1.count } == Catalog.shared.plants.count + Catalog.shared.items.count + Catalog.shared.materials.count)
        for k in CatalogEntry.Kind.allCases {
            let all = CatalogBook.find(k, category: nil)
            #expect(!all.isEmpty && Set(all.map(\.id)).count == all.count)
            #expect(CatalogBook.categories(k).reduce(0) { $0 + CatalogBook.find(k, category: $1).count } == all.count)
            #expect(all.allSatisfy { !$0.name.isEmpty && $0.prices.allSatisfy { $0.price > 0 } })
        }
        #expect(CatalogBook.entries.values.joined().contains { !$0.prices.isEmpty })
    }

    // MARK: Top Shelf

    @Test func topShelfRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { TopShelfFeed.clear(in: folder) }
        let one = TopShelfFeed.Item(id: "p 1/2", title: "Maple", subtitle: "Approved", image: nil)
        #expect(try TopShelfFeed.write([(one, Data([1, 2, 3]))], in: folder))
        let f = TopShelfFeed.read(in: folder)
        #expect(f.items.first?.title == "Maple")
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(try #require(f.items.first?.image)).path))
        #expect(try !TopShelfFeed.write([(one, Data([1, 2, 3]))], in: folder))
        #expect(try TopShelfFeed.write([], in: folder))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["feed.json"])
        #expect(try !TopShelfFeed.write([(one, nil)], in: nil))
        #expect(TopShelfFeed.projectID(from: TopShelfFeed.link("abc-1_2")) == "abc-1_2")
        #expect(TopShelfFeed.projectID(from: URL(string: "https://project/abc")!) == nil)
    }
}

import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct CRMTests {
    func sample() throws -> Project {
        try Project.decode(try Data(contentsOf: Bundle.module.url(forResource: "Fixtures/Sample-Backyard.landscapelogics.json", withExtension: nil)!))
    }

    @Test func legacyProjectDecodesWithoutCRMOrClientContactFields() throws {
        // Sample-Backyard.landscapelogics.json predates CRM and clientPhone/clientEmail fields.
        let p = try sample()
        #expect(p.crm == nil)
        #expect(p.info.clientPhone == "")
        #expect(p.info.clientEmail == "")
    }

    @Test func legacyClientsMigrateToFirstAccountAndLaterAccountsStayPartitioned() throws {
        let legacy = ClientRecord(id: "legacy", name: "Legacy Client", modified: 1)
        let record = try JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy))
        let oldData = try JSONSerialization.data(withJSONObject: ["clients": [record]])
        var database = try JSONDecoder().decode(CRMDatabase.self, from: oldData)

        #expect(database.activateAccount("account-a") == [legacy])
        #expect(database.clients(forAccount: nil).isEmpty)

        let a = ClientRecord(id: "a", name: "Account A", modified: 2)
        database.setClients([a], forAccount: "account-a")
        #expect(database.activateAccount("account-b").isEmpty)
        let b = ClientRecord(id: "b", name: "Account B", modified: 3)
        database.setClients([b], forAccount: "account-b")
        let local = ClientRecord(id: "local", name: "Local Client", modified: 4)
        database.setClients([local], forAccount: nil)

        #expect(database.clients(forAccount: "account-a") == [a])
        #expect(database.clients(forAccount: "account-b") == [b])
        #expect(database.clients(forAccount: nil) == [local])
    }

    @Test func accountProjectFoldersArePurgedAndAddedOnlyToEachTransientScan() {
        let accountA = "/Users/test/Library/Application Support/Landscape Logics for Mac/Account/A/Projects"
        let accountB = "/Users/test/Library/Application Support/Landscape Logics for Mac/Account/B/Projects"
        var database = CRMDatabase(watchedFolders: ["/Users/test/Company Projects", accountA, accountB])

        let purged = database.purgeAccountProjectFolders()
        #expect(purged)
        #expect(database.watchedFolders == ["/Users/test/Company Projects"])
        let scanned = database.projectScanFolders(accountProjectsFolder: accountB)
        #expect(scanned == ["/Users/test/Company Projects", accountB])
        #expect(database.watchedFolders == ["/Users/test/Company Projects"])
        #expect(!CRMDatabase.isAccountProjectsFolder("/Users/test/Company Projects"))
    }

    @Test func staleAccountSessionLeaseIsInvalidAfterRebinding() {
        var leases = AccountSessionLeases()
        let first = leases.bind(uid: "account-a")
        let renewed = leases.bind(uid: "account-a")
        let second = leases.bind(uid: "account-b")

        #expect(!leases.isCurrent(first))
        #expect(!leases.isCurrent(renewed))
        #expect(leases.isCurrent(second))
        leases.invalidate()
        #expect(!leases.isCurrent(second))
        #expect(leases.current == nil)
    }

    @Test func crmRoundTripEncodingPreservesAllFields() throws {
        var p = try sample()
        p.info.client = "Sarah & Mark Smith"
        p.info.clientPhone = "(555) 234-5678"
        p.info.clientEmail = "smith.family@example.com"
        p.info.address = "478 Aria Lane, Westfield, IN"

        var prop = ProposalSettings(
            quoteNumber: "GW-2026-042",
            issueDate: "2026-05-01",
            expirationDate: "2026-05-31",
            depositPercent: 35,
            scopeSummary: "Full backyard patio, outdoor kitchen, and native plantings."
        )
        prop.addOns = [
            ProposalAddOn(label: "Low-Voltage Lighting Package", description: "12 brass path lights + transformer", price: 3800, included: true),
            ProposalAddOn(label: "Smart Irrigation Upgrade", description: "Wi-Fi 8-zone controller", price: 1450, included: false),
        ]

        var crm = ProjectCRM(
            stage: .proposalSent,
            clientID: "cli_test1",
            optionLabel: "Option B — Better",
            nextFollowUpDate: "2026-05-08",
            nextFollowUpNote: "Call to review paver sample colors",
            revisions: [
                RevisionItem(title: "Swap maple for river birch", done: false, costDelta: 250),
                RevisionItem(title: "Add 6 path lights along driveway", done: true, costDelta: 900),
            ],
            proposal: prop
        )
        crm.addActivity("Met on site — wants low-maintenance natives", kind: .visit)
        crm.addActivity("Emailed 3D video walkthrough", kind: .email)
        p.crm = crm

        let data = try p.encoded()
        let decoded = try Project.decode(data)

        #expect(decoded.crm == crm)
        #expect(decoded.info.clientPhone == "(555) 234-5678")
        #expect(decoded.info.clientEmail == "smith.family@example.com")
        #expect(decoded.crm?.openRevisionCount == 1)
        #expect(abs((decoded.crm?.revisionCostDelta ?? 0) - 1150) < 0.01)
        #expect(decoded.crm?.activities.count == 2)
        #expect(decoded.crm?.activities.first?.kind == ActivityKind.email)
    }

    @Test func followUpStatusDetectsOverdueDueTodayAndUpcoming() {
        let cal = Calendar(identifier: .gregorian)
        let ref = CRMDate.parseISO("2026-06-15")!

        var crm = ProjectCRM(stage: .proposalSent)
        crm.nextFollowUpDate = CRMDate.isoString(cal.date(byAdding: .day, value: -3, to: ref)!)
        #expect(crm.followUpStatus(relativeTo: ref) == .overdue(3))
        #expect(crm.followUpStatus(relativeTo: ref)?.isUrgent == true)

        crm.nextFollowUpDate = "2026-06-15"
        #expect(crm.followUpStatus(relativeTo: ref) == .dueToday)
        #expect(crm.followUpStatus(relativeTo: ref)?.isUrgent == true)

        crm.nextFollowUpDate = CRMDate.isoString(cal.date(byAdding: .day, value: 4, to: ref)!)
        #expect(crm.followUpStatus(relativeTo: ref) == .upcoming(4))
        #expect(crm.followUpStatus(relativeTo: ref)?.isUrgent == false)

        crm.nextFollowUpDate = nil
        #expect(crm.followUpStatus(relativeTo: ref) == nil)
    }

    @Test func externalCRMCSVExportsContainRequiredSchemasAndData() throws {
        var p = try sample()
        p.name = "Smith Backyard, Option B"
        p.info.client = "Sarah Smith"
        p.info.clientEmail = "sarah@example.com"
        p.info.clientPhone = "555-0199"
        p.info.address = "478 Aria Ln, Westfield"

        var prop = ProposalSettings(quoteNumber: "GW-2026-099")
        prop.addOns = [
            ProposalAddOn(label: "Fire Bowl Upgrade", description: "36-inch gas fire bowl", price: 4200, included: true),
            ProposalAddOn(label: "Landscape Audio", description: "4 rock speakers", price: 2900, included: false),
        ]
        p.crm = ProjectCRM(stage: .proposalSent, proposal: prop)
        let site = SiteModel(p)
        let client = ClientRecord(name: "Sarah Smith", phone: "555-0199", email: "sarah@example.com", address: "478 Aria Ln, Westfield", leadSource: "Referral", budgetRange: "$60,000 – $120,000")

        // Jobber
        let jobber = CRMExport.csv(for: .jobber, project: p, site: site, client: client)
        #expect(jobber.hasPrefix("Quote #,Title,Client Name,Client Email"))
        #expect(jobber.contains("GW-2026-099"))
        #expect(jobber.contains("\"Smith Backyard, Option B\"")) // Properly CSV-escaped comma
        #expect(jobber.contains("Fire Bowl Upgrade"))
        #expect(jobber.contains("Landscape Audio"))

        // LMN
        let lmn = CRMExport.csv(for: .lmn, project: p, site: site, client: client)
        #expect(lmn.hasPrefix("Estimate Name,Quote #,Client,Address,Cost Code,Division"))
        #expect(lmn.contains("300-HARD") || lmn.contains("400-SOFT"))
        #expect(lmn.contains("Fire Bowl Upgrade"))
        #expect(!lmn.contains("Landscape Audio")) // Unchecked optional excluded from LMN approved budget

        // Aspire
        let aspire = CRMExport.csv(for: .aspire, project: p, site: site, client: client)
        #expect(aspire.hasPrefix("Opportunity Name,Opportunity #,Client,Property Address,Service Type"))
        #expect(aspire.contains("GW-2026-099"))

        // QuickBooks (official QBO invoice/estimate import schema)
        let qb = CRMExport.csv(for: .quickbooks, project: p, site: site, client: client)
        #expect(qb.hasPrefix("*InvoiceNo,*Customer,Email,BillingAddress,*InvoiceDate,*DueDate"))
        #expect(qb.contains("Sarah Smith"))

        // HubSpot
        let hs = CRMExport.csv(for: .hubspot, project: p, site: site, client: client)
        #expect(hs.hasPrefix("Deal Name,Pipeline,Deal Stage,Amount,Close Date,Contact Name"))
        #expect(hs.contains("Referral"))
        #expect(hs.contains("Proposal Sent"))
    }

    @Test func proposalMailtoURLPrefillsRecipientSubjectAndTotals() throws {
        var p = try sample()
        p.name = "Aria Lane Master Plan"
        p.info.client = "Brett"
        p.info.clientEmail = "brett@example.com"
        p.crm = ProjectCRM(stage: .proposalSent, proposal: ProposalSettings(quoteNumber: "GW-2026-007", depositPercent: 30))
        let brand = CompanyBrandProfile(companyName: "Evergreen Design Build", phone: "(317) 555-0100")

        let url = CRMExport.proposalMailtoURL(project: p, site: SiteModel(p), brand: brand)
        #expect(url != nil)
        let str = url?.absoluteString ?? ""
        #expect(str.hasPrefix("mailto:brett@example.com?"))
        #expect(str.contains("GW-2026-007"))
        #expect(str.contains("Aria%20Lane%20Master%20Plan"))
        #expect(str.contains("Evergreen%20Design%20Build"))
    }
}

// External CRM & accounting handoff: structured CSV exporters for Jobber, LMN, Aspire,
// QuickBooks, and HubSpot, plus a pre-filled mailto: proposal email generator.

import Foundation

public enum CRMExportTarget: String, CaseIterable, Identifiable, Sendable {
    case jobber
    case lmn
    case aspire
    case quickbooks
    case hubspot

    public var id: Self { self }

    public var label: String {
        switch self {
        case .jobber: "Jobber (Quotes & Client)"
        case .lmn: "LMN (Estimate & Cost Codes)"
        case .aspire: "Aspire (Work Ticket & Proposal)"
        case .quickbooks: "QuickBooks (Estimate / Invoice)"
        case .hubspot: "HubSpot (Deal & Contact)"
        }
    }

    public var fileSuffix: String {
        switch self {
        case .jobber: "jobber-quote"
        case .lmn: "lmn-estimate"
        case .aspire: "aspire-proposal"
        case .quickbooks: "quickbooks-estimate"
        case .hubspot: "hubspot-deal"
        }
    }
}

public enum CRMExport {
    private static func esc(_ s: String) -> String {
        (s.contains(",") || s.contains("\"") || s.contains("\n") || s.contains("\r"))
            ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            : s
    }

    private static func row(_ cols: [String]) -> String {
        cols.map(esc).joined(separator: ",")
    }

    private static func money(_ v: Double) -> String {
        String(format: "%.2f", v)
    }

    private static func qtyStr(_ q: Double, unit: String) -> String {
        unit == "ea" ? String(format: "%.0f", q) : String(format: "%.1f", q)
    }

    private static func lmnDivision(for category: String) -> (code: String, division: String) {
        switch category {
        case "hardscape", "deck", "wall", "fence", "planter", "pergola", "kitchen", "stairs":
            return ("300-HARD", "Hardscape & Construction")
        case "water":
            return ("350-WATER", "Pools & Water Features")
        case "plant":
            return ("400-SOFT", "Softscape & Planting")
        case "irrigation":
            return ("450-IRR", "Irrigation")
        case "light":
            return ("500-LIGHT", "Landscape Lighting")
        case "grading":
            return ("200-SITE", "Site Prep & Grading")
        default:
            return ("900-MISC", "Allowances & Custom")
        }
    }

    /// Exports project estimate and client metadata in the target CRM / accounting CSV schema.
    public static func csv(
        for target: CRMExportTarget,
        project: Project,
        site: SiteModel,
        client: ClientRecord? = nil
    ) -> String {
        let lines = SmartData.estimate(project, site: site)
        let crm = project.crm ?? ProjectCRM()
        let prop = crm.proposal ?? ProposalSettings()
        let clientName = nonEmpty(client?.name, project.info.client, fallback: project.name)
        let clientEmail = nonEmpty(client?.email, project.info.clientEmail)
        let clientPhone = nonEmpty(client?.phone, project.info.clientPhone)
        let address = nonEmpty(client?.address, project.info.address, fallback: project.site.address)
        let subtotal = lines.reduce(0) { $0 + $1.total }
        let includedAddOns = prop.addOns.filter(\.included)
        let grandTotal = subtotal + includedAddOns.reduce(0) { $0 + $1.price }

        var out: [String] = []
        switch target {
        case .jobber:
            out.append(row(["Quote #", "Title", "Client Name", "Client Email", "Client Phone", "Property Address", "Line Item Name", "Description", "Qty", "Unit", "Unit Price", "Total", "Optional", "Stage"]))
            for l in lines {
                out.append(row([prop.quoteNumber, project.name, clientName, clientEmail, clientPhone, address, l.label, l.category.capitalized, qtyStr(l.qty, unit: l.unit), l.unit, money(l.unitPrice), money(l.total), "No", crm.stage.label]))
            }
            for opt in prop.addOns {
                out.append(row([prop.quoteNumber, project.name, clientName, clientEmail, clientPhone, address, opt.label, opt.description, "1", "ea", money(opt.price), money(opt.price), opt.included ? "No" : "Yes", crm.stage.label]))
            }

        case .lmn:
            out.append(row(["Estimate Name", "Quote #", "Client", "Address", "Cost Code", "Division", "Item", "Quantity", "Unit", "Unit Price", "Total Price", "Stage"]))
            for l in lines {
                let div = lmnDivision(for: l.category)
                out.append(row([project.name, prop.quoteNumber, clientName, address, div.code, div.division, l.label, qtyStr(l.qty, unit: l.unit), l.unit, money(l.unitPrice), money(l.total), crm.stage.label]))
            }
            for opt in prop.addOns where opt.included {
                out.append(row([project.name, prop.quoteNumber, clientName, address, "900-OPT", "Approved Add-On", opt.label, "1", "ea", money(opt.price), money(opt.price), crm.stage.label]))
            }

        case .aspire:
            out.append(row(["Opportunity Name", "Opportunity #", "Client", "Property Address", "Service Type", "Item Name", "Qty", "Unit", "Unit Rate", "Extended Price", "Stage"]))
            for l in lines {
                let div = lmnDivision(for: l.category)
                out.append(row([project.name, prop.quoteNumber, clientName, address, div.division, l.label, qtyStr(l.qty, unit: l.unit), l.unit, money(l.unitPrice), money(l.total), crm.stage.label]))
            }
            for opt in prop.addOns where opt.included {
                out.append(row([project.name, prop.quoteNumber, clientName, address, "Add-On", opt.label, "1", "ea", money(opt.price), money(opt.price), crm.stage.label]))
            }

        case .quickbooks:
            out.append(row(["*InvoiceNo", "*Customer", "Email", "BillingAddress", "*InvoiceDate", "*DueDate", "Item(Product/Service)", "ItemDescription", "ItemQuantity", "ItemRate", "*ItemAmount", "Memo"]))
            for l in lines {
                out.append(row([prop.quoteNumber, clientName, clientEmail, address, prop.issueDate, prop.expirationDate, l.label, "\(l.category.capitalized) (\(l.unit))", qtyStr(l.qty, unit: l.unit), money(l.unitPrice), money(l.total), project.name]))
            }
            for opt in prop.addOns where opt.included {
                out.append(row([prop.quoteNumber, clientName, clientEmail, address, prop.issueDate, prop.expirationDate, opt.label, opt.description, "1", money(opt.price), money(opt.price), project.name]))
            }

        case .hubspot:
            out.append(row(["Deal Name", "Pipeline", "Deal Stage", "Amount", "Close Date", "Contact Name", "Contact Email", "Contact Phone", "Property Address", "Lead Source", "Next Follow-Up", "Notes"]))
            let dealName = crm.optionLabel.map { "\(project.name) — \($0)" } ?? project.name
            let notes = [project.info.notes, crm.nextFollowUpNote ?? ""].filter { !$0.isEmpty }.joined(separator: " | ")
            out.append(row([dealName, "Landscape Design", crm.stage.label, money(grandTotal), prop.expirationDate, clientName, clientEmail, clientPhone, address, client?.leadSource ?? "", crm.nextFollowUpDate ?? "", notes]))
        }
        return out.joined(separator: "\n") + "\n"
    }

    /// Builds a pre-filled `mailto:` URL for emailing a client proposal summary.
    public static func proposalMailtoURL(
        project: Project,
        site: SiteModel,
        brand: CompanyBrandProfile,
        client: ClientRecord? = nil
    ) -> URL? {
        let lines = SmartData.estimate(project, site: site)
        let crm = project.crm ?? ProjectCRM()
        let prop = crm.proposal ?? ProposalSettings()
        let email = nonEmpty(client?.email, project.info.clientEmail)
        let clientName = nonEmpty(client?.name, project.info.client, fallback: "there")
        let address = nonEmpty(client?.address, project.info.address, fallback: project.site.address)
        let company = nonEmpty(brand.companyName, project.info.company, fallback: "Landscape Logics Design")
        let subtotal = lines.reduce(0) { $0 + $1.total }
        let includedAddOns = prop.addOns.filter(\.included).reduce(0) { $0 + $1.price }
        let total = subtotal + includedAddOns
        let deposit = total * max(0, min(100, prop.depositPercent)) / 100.0
        let totalStr = total.formatted(.currency(code: "USD").precision(.fractionLength(0)))
        let depositStr = deposit.formatted(.currency(code: "USD").precision(.fractionLength(0)))

        let subject = "Landscape Design Proposal — \(project.name) (\(prop.quoteNumber))"
        var bodyLines: [String] = [
            "Hi \(clientName),",
            "",
            "Please find attached your landscape design proposal for \(project.name)\(address.isEmpty ? "" : " at \(address)").",
            "",
            "Proposal Summary:",
            "• Quote #: \(prop.quoteNumber)",
            "• Estimated Investment: \(totalStr)",
            "• Deposit (\(Int(prop.depositPercent.rounded()))%): \(depositStr)",
            "• Valid Through: \(CRMDate.displayShort(prop.expirationDate))",
        ]
        if let opt = crm.optionLabel, !opt.isEmpty {
            bodyLines.append("• Design Option: \(opt)")
        }
        if !prop.scopeSummary.isEmpty {
            bodyLines.append("")
            bodyLines.append(prop.scopeSummary)
        }
        bodyLines += [
            "",
            "Let me know if you'd like to walk through the 3D views together or adjust any options.",
            "",
            "Best regards,",
            nonEmpty(project.info.designer, company),
            company,
            brand.phone,
        ].filter { !$0.isEmpty }

        var comps = URLComponents()
        comps.scheme = "mailto"
        comps.path = email
        comps.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: bodyLines.joined(separator: "\n")),
        ]
        return comps.url
    }

    private static func nonEmpty(_ values: String?..., fallback: String = "") -> String {
        for v in values {
            if let s = v?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty { return s }
        }
        return fallback
    }
}

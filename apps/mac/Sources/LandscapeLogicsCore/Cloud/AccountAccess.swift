// Who may use Landscape Logics: the owner, or someone on the access list at access/{lowercase email}, the same check the
// web app makes (src/cloud/auth.ts there) and firestore.rules enforces. Admins manage the list, as in the web app's
// Manage access (src/cloud/access.ts there); only admins can read or change it.

import Foundation

public enum AccountRole: String, Sendable, CaseIterable {
    case admin, member

    public var label: String { self == .admin ? "Admin" : "Member" }
}

/// One person on the access list.
public struct AccessEntry: Equatable, Sendable, Identifiable {
    public var email: String
    public var role: AccountRole
    public var addedBy: String?
    public var addedAt: Double?
    public var id: String { email }

    public init(email: String, role: AccountRole, addedBy: String? = nil, addedAt: Double? = nil) {
        self.email = email
        self.role = role
        self.addedBy = addedBy
        self.addedAt = addedAt
    }
}

public enum AccessError: LocalizedError, Equatable {
    case invalidEmail, ownerAlwaysHasAccess
    public var errorDescription: String? {
        switch self {
        case .invalidEmail: "Enter a full Google email address, like name@gmail.com."
        case .ownerAlwaysHasAccess: "The owner always has access."
        }
    }
}

public enum AccountAccess {
    /// The signed-in person's role, or nil if they aren't allowed in.
    public static func role(for session: FirebaseSession, http: CloudHTTP) async throws -> AccountRole? {
        let email = session.email.lowercased()
        guard !email.isEmpty, session.emailVerified else { return nil }
        if email == CloudConfig.ownerEmail { return .admin }
        guard let entry = try await FirestoreREST.getDocument("access/\(email)", idToken: session.idToken, http: http) else { return nil }
        return entry["role"]?.stringValue == "admin" ? .admin : .member
    }

    // MARK: - The access list (admins only)

    /// The same check as the web app's isValidEmail.
    public static func isValidEmail(_ email: String) -> Bool {
        email.trimmingCharacters(in: .whitespaces).range(of: #"^[^\s@/]+@[^\s@/]+\.[^\s@/]+$"#, options: .regularExpression) != nil
    }

    /// Everyone on the list, by email. The owner isn't on it (the owner always has access).
    public static func list(idToken: String, http: CloudHTTP) async throws -> [AccessEntry] {
        try await CloudProjects.listDocuments("access", idToken: idToken, http: http).map { id, fields in
            AccessEntry(email: id, role: fields["role"] as? String == "admin" ? .admin : .member,
                        addedBy: fields["addedBy"] as? String, addedAt: fields["addedAt"] as? Double)
        }
        .sorted { $0.email < $1.email }
    }

    /// Adds someone, or changes their role. `by` is the signed-in admin's email.
    @discardableResult
    public static func grant(_ email: String, role: AccountRole, by: String, idToken: String, http: CloudHTTP,
                             now: Date = Date()) async throws -> AccessEntry {
        let e = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard isValidEmail(e) else { throw AccessError.invalidEmail }
        let entry = AccessEntry(email: e, role: role, addedBy: by.lowercased(), addedAt: (now.timeIntervalSince1970 * 1000).rounded())
        let fields: [String: Any] = ["email": e, "role": role.rawValue, "addedBy": entry.addedBy ?? "", "addedAt": entry.addedAt ?? 0]
        try await CloudProjects.commit([CloudProjects.update("access/\(e)", fields)], idToken: idToken, http: http)
        return entry
    }

    /// Removes someone: their next sign-in is refused. Their projects are kept.
    public static func revoke(_ email: String, idToken: String, http: CloudHTTP) async throws {
        let e = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard e != CloudConfig.ownerEmail else { throw AccessError.ownerAlwaysHasAccess }
        try await CloudProjects.commit([["delete": CloudProjects.documentName("access/\(e)")]], idToken: idToken, http: http)
    }
}

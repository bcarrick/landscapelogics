// Sign-in screen and account menu, matching the web app's (src/ui/SignIn.tsx and AccountChip.tsx there).

import AppKit
import LandscapeLogicsCore
import SwiftUI

/// Shown until the allowed Google account is signed in.
struct AccountSignInView: View {
    @State private var account = AccountStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "mountain.2.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.22, green: 0.42, blue: 0.27)))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Landscape Logics").font(.headline)
                    Text("Landscape Studio").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 6)
            content
            if let error = account.error {
                Text(error)
                    .font(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(28)
        .frame(width: 420)
        .background(RoundedRectangle(cornerRadius: 16).fill(.background).shadow(radius: 12))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var content: some View {
        switch account.status {
        case .loading:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Loading…").foregroundStyle(.secondary)
            }
        case .denied:
            Text("This account doesn’t have access").font(.title2.bold())
            Text("You’re signed in as \(Text(account.email ?? "").bold()). Landscape Logics is private: ask its owner to add this address, or sign in with an account that has access.")
                .fixedSize(horizontal: false, vertical: true)
            Button("Use a Different Account") {
                Task {
                    guard await account.signOut() else { return }
                    await account.signIn()
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(account.isSigningOut)
            HStack {
                Button("Check Again") { Task { await account.recheckAccess() } }
                Button("Sign Out") { Task { await account.signOut() } }
                    .disabled(account.isSigningOut)
            }
        case .signedOut, .signedIn:
            if account.waitingForBrowser {
                Text("Finish signing in in your browser").font(.title2.bold())
                Text("Google’s sign-in page opened in your web browser. Choose your account there, then come back to Landscape Logics.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Waiting for Google…").foregroundStyle(.secondary)
                }
                Button("Cancel") { account.cancelSignIn() }
            } else {
                Text("Sign in to continue").font(.title2.bold())
                Text("Your projects are saved to your account, so they’re there on any computer you sign in from.")
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    Task { await account.signIn() }
                } label: {
                    Label("Continue with Google", systemImage: "person.crop.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }
}

/// The signed-in account, with Manage Access (admins) and Sign Out.
struct AccountMenu: View {
    @State private var account = AccountStore.shared
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if account.isSignedIn, let email = account.email {
            Menu {
                Text(email)
                Text(account.role == .admin ? "Admin" : "Member")
                Divider()
                if account.role == .admin {
                    Button("Manage Access…") { openWindow(id: ManageAccessView.windowID) }
                }
                Button("Sign Out") { Task { await account.signOut() } }
                    .disabled(account.isSigningOut)
            } label: {
                Label(email, systemImage: "person.crop.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Signed in to your Landscape Logics account")
        }
    }
}

/// Account items in the app menu.
struct AccountCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .appInfo) {
            AccountMenuItems()
        }
    }
}

private struct AccountMenuItems: View {
    @State private var account = AccountStore.shared
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        if account.isSignedIn {
            if account.role == .admin {
                Button("Manage Access…") { openWindow(id: ManageAccessView.windowID) }
            }
            Button("Sign Out of \(account.email ?? "Landscape Logics")") { Task { await account.signOut() } }
                .disabled(account.isSigningOut)
            // For an admin to register under App Check → Manage debug tokens (Cloud/AppCheck.swift). It's a secret.
            Button("Copy App Check Token for This Mac") {
                guard let token = AppCheckDebugToken().value() else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(token, forType: .string)
            }
        } else {
            Button("Sign In to Landscape Logics…") {
                Task {
                    await account.signIn()
                    // Only the sign-in screen shows account.error, and it isn't on screen when this menu is used,
                    // so a failure here (such as a build without the client secret) would otherwise look like nothing happened.
                    if let message = account.error { Self.showSignInError(message) }
                }
            }
            .disabled(account.waitingForBrowser)
        }
        Divider()
    }

    @MainActor private static func showSignInError(_ message: String) {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Couldn’t Sign In"
        alert.informativeText = message
        alert.runModal()
    }
}

/// Where the account's copies stand, next to the account menu.
struct AccountSyncStatusView: View {
    @State private var sync = AccountSync.shared

    var body: some View {
        label
            .font(.caption)
            .lineLimit(1)
            .fixedSize()
    }

    @ViewBuilder private var label: some View {
        switch sync.status {
        case .off:
            EmptyView()
        case .syncing:
            Label("Syncing…", systemImage: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
        case .synced:
            Label(sync.lastSynced.map { "Synced \($0.formatted(date: .omitted, time: .shortened))" } ?? "Synced", systemImage: "checkmark.icloud")
                .foregroundStyle(.secondary)
        case .offline:
            Label("Offline", systemImage: "icloud.slash").foregroundStyle(.orange)
                .help("Changes upload when you’re back online")
        case .failed(let message):
            Label("Sync problem", systemImage: "exclamationmark.icloud").foregroundStyle(.red).help(message)
        }
    }
}

/// Shown in a project window when the account has a newer copy of the project (saved on another computer).
struct NewerInAccountBanner: View {
    let projectID: String
    @State private var sync = AccountSync.shared

    var body: some View {
        if sync.newerInCloud.contains(projectID) {
            HStack(spacing: 10) {
                Image(systemName: "icloud.and.arrow.down")
                Text("A newer version of this project was saved on another computer.")
                Spacer()
                Button("Reload") { Task { await sync.reloadFromCloud(projectID) } }
                    .help("Replace this window’s design with the account’s newer copy (Undo brings yours back)")
            }
            .font(.callout)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Color.accentColor.opacity(0.15))
        }
    }
}

/// Manage access, as in the web app (src/ui/AccessDialog.tsx there): admins add or remove the Google accounts that
/// can sign in and choose who else is an admin.
struct ManageAccessView: View {
    static let windowID = "manage-access"

    @State private var account = AccountStore.shared
    @State private var people: [AccessEntry]?
    @State private var email = ""
    @State private var role: AccountRole = .member
    @State private var error: String?
    @State private var busy = false
    /// The last person removed, for Undo.
    @State private var removed: AccessEntry?

    private var me: String { (account.email ?? "").lowercased() }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if account.role != .admin {
                ContentUnavailableView("Only admins can manage access", systemImage: "lock",
                                       description: Text("Ask the owner, \(CloudConfig.ownerEmail), to make you an admin."))
            } else {
                Label("People sign in with Google using these addresses. Each person has their own private projects and clients.",
                      systemImage: "person.2")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)

                HStack {
                    TextField("name@gmail.com", text: $email)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await add() } }
                    Picker("Role", selection: $role) {
                        ForEach(AccountRole.allCases.reversed(), id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Button { Task { await add() } } label: { Label("Add", systemImage: "person.badge.plus") }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy || email.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if let error {
                    Text(error).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                }
                if let removed {
                    HStack {
                        Text("Removed \(removed.email)").font(.callout)
                        Spacer()
                        Button("Undo") { Task { await undoRemove(removed) } }
                    }
                }

                List {
                    HStack {
                        emailLabel(CloudConfig.ownerEmail)
                        Spacer()
                        Label("Owner", systemImage: "crown").foregroundStyle(.secondary)
                    }
                    if let people {
                        ForEach(people.filter { $0.email != CloudConfig.ownerEmail }) { p in row(p) }
                        if people.filter({ $0.email != CloudConfig.ownerEmail }).isEmpty {
                            Text("No one else yet. Add a Google address above.").foregroundStyle(.secondary)
                        }
                    } else if error == nil {
                        HStack { ProgressView().controlSize(.small); Text("Loading…").foregroundStyle(.secondary) }
                    }
                }
                .frame(minHeight: 220)

                Text("Admins can manage this list. Removing someone stops their next sign-in; their projects are kept.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(20)
        .frame(width: 520)
        .background(WindowReader { AccountViewWindowRegistry.register($0) })
        .task(id: account.role) { if account.role == .admin { await load() } }
    }

    private func row(_ p: AccessEntry) -> some View {
        HStack {
            emailLabel(p.email)
                .help(p.addedBy.map { "Added by \($0)" } ?? "")
            Spacer()
            Picker("Role", selection: Binding(get: { p.role }, set: { r in Task { await change(p, to: r) } })) {
                ForEach(AccountRole.allCases.reversed(), id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
            Button { Task { await remove(p) } } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless)
                .disabled(p.email == me)
                .help(p.email == me ? "You can’t remove yourself" : "Remove \(p.email)")
        }
    }

    private func emailLabel(_ e: String) -> some View {
        HStack(spacing: 6) {
            Text(e)
            if e == me { Text("you").font(.caption2.bold()).padding(.horizontal, 5).background(Capsule().fill(.quaternary)) }
        }
    }

    private func session() async throws -> String { try await account.validSession().idToken }

    private func load() async {
        do {
            people = try await AccountAccess.list(idToken: try await session(), http: account.http)
        } catch {
            self.error = "Couldn’t load the access list: \(error.localizedDescription)"
        }
    }

    private func add() async {
        let e = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard AccountAccess.isValidEmail(e) else { error = AccessError.invalidEmail.localizedDescription; return }
        if e == CloudConfig.ownerEmail || people?.contains(where: { $0.email == e }) == true {
            error = "\(e) already has access."
            return
        }
        busy = true
        defer { busy = false }
        error = nil
        do {
            try await AccountAccess.grant(e, role: role, by: me, idToken: try await session(), http: account.http)
            email = ""
            role = .member
            removed = nil
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func change(_ p: AccessEntry, to r: AccountRole) async {
        guard r != p.role else { return }
        do {
            try await AccountAccess.grant(p.email, role: r, by: me, idToken: try await session(), http: account.http)
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func remove(_ p: AccessEntry) async {
        do {
            try await AccountAccess.revoke(p.email, idToken: try await session(), http: account.http)
            removed = p
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func undoRemove(_ p: AccessEntry) async {
        do {
            try await AccountAccess.grant(p.email, role: p.role, by: me, idToken: try await session(), http: account.http)
            removed = nil
            await load()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

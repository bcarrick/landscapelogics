// The active account's native Studio appearance. Local state is account-partitioned and is the durable upload queue.

import AppKit
import LandscapeLogicsCore
import Observation
import SwiftUI

@MainActor
@Observable
final class StudioAppearanceStore {
    static let shared = StudioAppearanceStore()

    private(set) var theme: StudioTheme = .dark
    private(set) var accountUID: String?
    @ObservationIgnored private let defaults: UserDefaults

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var pendingUpload: Bool {
        guard let accountUID else { return false }
        return localState(for: accountUID)?.pendingUpload ?? false
    }

    func activate(uid: String) {
        guard FieldVisits.isSafeSegment(uid) else {
            deactivate()
            return
        }
        accountUID = uid
        setTheme(StudioPreferenceStorage.load(uid: uid, defaults: defaults).preference.studioTheme)
    }

    func deactivate() {
        accountUID = nil
        setTheme(.dark)
    }

    func choose(_ next: StudioTheme, now: Date = Date()) {
        setTheme(next)
        guard let uid = accountUID, AccountStore.shared.uid == uid else { return }
        let current = StudioPreferenceStorage.load(uid: uid, defaults: defaults)
        let clock = Int64(now.timeIntervalSince1970 * 1000)
        let preference = StudioPreference(
            studioTheme: next,
            modified: max(0, clock, current.preference.modified + 1)
        )
        StudioPreferenceStorage.save(
            StoredStudioPreference(preference: preference, pendingUpload: true),
            uid: uid,
            defaults: defaults
        )
        AccountSync.shared.appearanceChanged(for: uid)
    }

    func localState(for uid: String) -> StoredStudioPreference? {
        guard FieldVisits.isSafeSegment(uid) else { return nil }
        return StudioPreferenceStorage.load(uid: uid, defaults: defaults)
    }

    /// Applies a cloud winner only to the account that is still active.
    @discardableResult
    func applyRemote(_ preference: StudioPreference, uid: String) -> Bool {
        guard accountUID == uid, AccountStore.shared.uid == uid else { return false }
        let current = StudioPreferenceStorage.load(uid: uid, defaults: defaults)
        guard preference.modified >= current.preference.modified else { return false }
        StudioPreferenceStorage.save(
            StoredStudioPreference(preference: preference),
            uid: uid,
            defaults: defaults
        )
        setTheme(preference.studioTheme)
        return true
    }

    /// Clears only the exact durable queue item that reached Firestore.
    func markUploaded(_ preference: StudioPreference, uid: String) {
        guard accountUID == uid, AccountStore.shared.uid == uid else { return }
        let current = StudioPreferenceStorage.load(uid: uid, defaults: defaults)
        guard current.pendingUpload, current.preference == preference else { return }
        StudioPreferenceStorage.save(
            StoredStudioPreference(preference: preference),
            uid: uid,
            defaults: defaults
        )
    }

    func applySystemAppearance() {
        let appearance = NSAppearance(named: LandscapeLogicsStyle.palette.appearance)
        NSApp.appearance = appearance
        for window in NSApp.windows {
            window.appearance = appearance
        }
    }

    private func setTheme(_ next: StudioTheme) {
        theme = next
        applySystemAppearance()
    }
}

struct LandscapeLogicsThemeModifier: ViewModifier {
    @State private var appearance = StudioAppearanceStore.shared

    func body(content: Content) -> some View {
        content
            .tint(LandscapeLogicsStyle.accent)
            .accentColor(LandscapeLogicsStyle.accent)
            .preferredColorScheme(LandscapeLogicsStyle.palette.colorScheme)
            .onAppear(perform: appearance.applySystemAppearance)
            .onChange(of: appearance.theme) { _, _ in appearance.applySystemAppearance() }
    }
}

extension View {
    func landscapeLogicsThemed() -> some View {
        modifier(LandscapeLogicsThemeModifier())
    }
}

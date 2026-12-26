// Settings: Appearance, AI Routing (AIRoutingSettingsView.swift), Features (the same groups as Studio on Windows and
// the web), General and Tool Tips.

import LandscapeLogicsCore
import SwiftUI

/// The feature choices, read and written as SwiftUI storage so every window updates as soon as a toggle changes.
struct FeatureFlagsStorage: DynamicProperty {
    @AppStorage(StudioFeatureFlags.storageKey) private var json = ""

    var flags: StudioFeatureFlags {
        get { StudioFeatureFlags(json: json) }
        nonmutating set { json = newValue.flags.isEmpty ? "" : newValue.json }
    }

    func isOn(_ f: StudioFeature) -> Bool { flags.isOn(f) }
}

/// Settings → Features: switch feature groups on or off so toolbars, menus and panels only show what is used.
struct FeatureSettings: View {
    private let features = FeatureFlagsStorage()

    var body: some View {
        let flags = features.flags
        Section {
            ForEach(StudioFeature.allCases.filter(\.defaultOn)) { row($0, flags) }
        } header: {
            HStack {
                Text("Features")
                Spacer()
                Text("\(flags.onCount) of \(StudioFeature.allCases.count) on").foregroundStyle(.secondary).monospacedDigit()
                Button("Show Everything") { features.flags = .allOn }.controlSize(.small)
                Button("Defaults") { features.flags = StudioFeatureFlags() }.controlSize(.small)
            }
        } footer: {
            Text("Turn off what you don’t use to hide its buttons and panels. Your projects keep all their data.")
                .font(.caption).foregroundStyle(.secondary)
        }
        Section {
            ForEach(StudioFeature.allCases.filter { !$0.defaultOn }) { row($0, flags) }
        } header: {
            Text("Specialist tools, off until you need them")
        }
    }

    private func row(_ f: StudioFeature, _ flags: StudioFeatureFlags) -> some View {
        Toggle(isOn: Binding(get: { flags.isOn(f) }, set: { on in
            var next = features.flags
            next.set(f, on)
            features.flags = next
        })) {
            Text(f.label)
            Text(f.description)
        }
    }
}

/// Settings → General: Studio's settings that apply to this app.
struct GeneralSettings: View {
    @AppStorage(PlanZoom.invertKey) private var invertZoom = false
    @AppStorage(PlanZoom.dragPansKey) private var dragPans = true

    var body: some View {
        Section("General") {
            Toggle(isOn: $invertZoom) {
                Text("Invert zoom")
                Text("Scroll the other way to zoom the site plan.")
            }
            Toggle(isOn: $dragPans) {
                Text("Drag to pan the plan")
                Text("Dragging an object that isn't selected pans the view. Click it first to move it.")
            }
        }
    }
}

/// The six Studio appearances, adapted to native macOS surfaces.
struct AppearanceSettings: View {
    @State private var appearance = StudioAppearanceStore.shared
    @State private var account = AccountStore.shared
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    var body: some View {
        Section {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(StudioTheme.allCases) { theme in
                    AppearanceCard(
                        theme: theme,
                        selected: appearance.theme == theme,
                        enabled: account.isSignedIn
                    ) {
                        appearance.choose(theme)
                    }
                }
            }
            .padding(.vertical, 4)
        } header: {
            HStack {
                Text("Appearance")
                Spacer()
                if appearance.pendingUpload {
                    Label("Waiting to sync", systemImage: "icloud")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            VStack(alignment: .leading, spacing: 5) {
                if account.isSignedIn {
                    Text("Choose a theme for app controls, windows, Project & CRM, the inspector, and map overlays. Your choice is saved for this account and stays available offline.")
                } else {
                    Text("Sign in to your Landscape Logics account to choose and sync an appearance on this Mac. The original dark appearance is shown until then.")
                }
                Text("This does not change a design document’s Plan style, colors, drawing, or exported construction documents.")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

private struct AppearanceCard: View {
    let theme: StudioTheme
    let selected: Bool
    let enabled: Bool
    let choose: () -> Void

    var body: some View {
        let palette = NativeStudioPalette(theme)
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 0) {
                appearancePreview(palette)
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(theme.name)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(palette.text)
                        Text(theme.description)
                            .font(.system(size: 10.5))
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(selected ? palette.accent : palette.secondaryText)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 9)
                .background(palette.panel)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? palette.accent : palette.border.opacity(0.65), lineWidth: selected ? 2 : 1)
            }
            .shadow(color: .black.opacity(selected ? 0.16 : 0.07), radius: selected ? 8 : 4, y: 2)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.72)
        .accessibilityLabel("\(theme.name), \(theme.description)")
        .accessibilityValue(selected ? "Selected" : "Not selected")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(enabled
              ? "Use the \(theme.name) appearance"
              : "Sign in to choose and sync an appearance")
    }

    private func appearancePreview(_ palette: NativeStudioPalette) -> some View {
        HStack(spacing: 0) {
            VStack(spacing: 7) {
                ForEach(0..<3, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(index == 0 ? palette.accent.opacity(0.9) : palette.secondaryText.opacity(0.3))
                        .frame(width: index == 0 ? 23 : 19, height: 5)
                }
            }
            .frame(width: 39)
            .frame(maxHeight: .infinity)
            .background(palette.bar)

            VStack(alignment: .leading, spacing: 8) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(palette.accentFill)
                    .frame(width: 55, height: 15)
                HStack(alignment: .top, spacing: 6) {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(palette.panelRaised)
                        .frame(width: 38, height: 29)
                        .overlay(alignment: .bottomLeading) {
                            Capsule()
                                .fill(palette.accent)
                                .frame(width: 20, height: 4)
                                .padding(5)
                        }
                    VStack(spacing: 4) {
                        Capsule().fill(palette.text.opacity(0.8)).frame(width: 31, height: 3)
                        Capsule().fill(palette.secondaryText.opacity(0.55)).frame(width: 27, height: 3)
                    }
                    .padding(.top, 5)
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.background)
        }
        .frame(height: 64)
        .background(palette.panelSubtle)
        .accessibilityHidden(true)
    }
}

enum PlanZoom {
    /// Studio's config.invertZoom.
    static let invertKey = "groundwork.invertZoom"
    static var inverted: Bool { UserDefaults.standard.bool(forKey: invertKey) }
    /// Studio's config.dragPans: on (the default), dragging an unselected object pans instead of moving it.
    static let dragPansKey = "groundwork.dragPans"
    static var dragPans: Bool { UserDefaults.standard.object(forKey: dragPansKey) as? Bool ?? true }
}

struct LandscapeLogicsSettingsView: View {
    @State private var account = AccountStore.shared

    var body: some View {
        Form {
            AppearanceSettings()
            if CloudAIRoutingPreferences.canConfigure(email: account.email) {
                AIRoutingSettings()
            }
            FeatureSettings()
            GeneralSettings()
            ToolTipsSettings()
        }
        .formStyle(.grouped)
        .background(LandscapeLogicsStyle.background)
        .frame(width: 720)
        .frame(minHeight: 700)
    }
}

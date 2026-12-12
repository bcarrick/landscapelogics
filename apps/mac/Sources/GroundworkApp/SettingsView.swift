// Settings: Features (the same groups as Studio on Windows and the web), General and Tool Tips.

import GroundworkCore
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

    var body: some View {
        Section("General") {
            Toggle(isOn: $invertZoom) {
                Text("Invert zoom")
                Text("Scroll the other way to zoom the site plan.")
            }
        }
    }
}

enum PlanZoom {
    /// Studio's config.invertZoom.
    static let invertKey = "groundwork.invertZoom"
    static var inverted: Bool { UserDefaults.standard.bool(forKey: invertKey) }
}

struct GroundworkSettingsView: View {
    var body: some View {
        Form {
            FeatureSettings()
            GeneralSettings()
            ToolTipsSettings()
        }
        .formStyle(.grouped)
        .frame(width: 520)
        .frame(minHeight: 560)
    }
}

// Feature groups people can switch on or off in Settings → Features, so the app only shows what they use: the same
// groups, names, descriptions and defaults as Studio on Windows and the web (packages/studio/src/app/features.ts).
// Off hides a group's buttons, menus, panels and shortcuts. It never changes or removes project data.

import Foundation

public enum StudioFeature: String, CaseIterable, Identifiable, Codable, Sendable {
    case propertyCapture
    case presentation
    case estimates
    case construction
    case analysis
    case camera
    case assistants
    case precision
    case fieldVisits

    public var id: Self { self }

    public var label: String {
        switch self {
        case .propertyCapture: "Property capture"
        case .presentation: "Presentation"
        case .estimates: "Estimates & proposals"
        case .construction: "Construction plans"
        case .analysis: "Site analysis"
        case .camera: "Advanced camera"
        case .assistants: "AI assistants"
        case .precision: "Precision drawing aids"
        case .fieldVisits: "Field visits"
        }
    }

    /// Studio's description, worded for the Mac's own controls where they differ.
    public var description: String {
        switch self {
        case .propertyCapture: "Start a design from an address with aerial imagery, the house outline and terrain."
        case .presentation: "The Present menu: saved views, photos, panoramas, video, AR and designing over a photo."
        case .estimates: "The live budget gauge, Smart Data with quantities and costs, the proposal PDF and the client pipeline."
        case .construction: "Construction documents: markup layers, sheet layout and PDF or DXF export."
        case .analysis: "The Analysis tab and the setbacks, drainage and sun map overlays."
        case .camera: "Walk and fly modes, eye-level and hero views, and quick lighting presets."
        case .assistants: "Design with AI (Gemini), AI proposal options and connecting Claude or ChatGPT."
        case .precision: "The 2D plan layers popover and cycling through overlapping objects."
        case .fieldVisits: "The Field visits inbox and Field summaries from the Landscape Logics Field app."
        }
    }

    /// On for new users. The core selling flow, the AI assistants and the precision drawing aids are on; specialist
    /// tools start off to keep the screen calm. Field visits starts off, as in the Windows and web editions.
    public var defaultOn: Bool {
        switch self {
        case .propertyCapture, .presentation, .estimates, .assistants, .precision: true
        case .construction, .analysis, .camera, .fieldVisits: false
        }
    }
}

/// The person's choices: only features they changed are stored, so new defaults reach everyone else.
public struct StudioFeatureFlags: Equatable, Sendable {
    public var flags: [StudioFeature: Bool]

    public init(_ flags: [StudioFeature: Bool] = [:]) { self.flags = flags }

    /// Where the choices live, as JSON (`{"construction": true}`), the same shape as Studio's config.features.
    public static let storageKey = "groundwork.features"

    public init(json: String) {
        let raw = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
        var flags: [StudioFeature: Bool] = [:]
        for (k, v) in raw { if let f = StudioFeature(rawValue: k), let b = v as? Bool { flags[f] = b } }
        self.flags = flags
    }

    public var json: String {
        let raw = Dictionary(uniqueKeysWithValues: flags.map { ($0.key.rawValue, $0.value) })
        guard let data = try? JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    /// Whether a feature is on: the person's own choice, else the default.
    public func isOn(_ f: StudioFeature) -> Bool { flags[f] ?? f.defaultOn }

    public mutating func set(_ f: StudioFeature, _ on: Bool) { flags[f] = on }

    /// Every feature switched on, for "Show everything".
    public static var allOn: StudioFeatureFlags { StudioFeatureFlags(Dictionary(uniqueKeysWithValues: StudioFeature.allCases.map { ($0, true) })) }

    public var onCount: Int { StudioFeature.allCases.filter(isOn).count }

    /// The features that are off here but on in `previous`: what to close when the choices change.
    public func turnedOff(since previous: StudioFeatureFlags) -> [StudioFeature] {
        StudioFeature.allCases.filter { previous.isOn($0) && !isOn($0) }
    }

    /// The choices stored on this Mac.
    public static func stored(_ defaults: UserDefaults = .standard) -> StudioFeatureFlags {
        StudioFeatureFlags(json: defaults.string(forKey: storageKey) ?? "")
    }
}

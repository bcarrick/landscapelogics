import Foundation

/// Same ids, labels and defaults as packages/studio/src/app/features.ts and the Mac/WinUI copies.
enum StudioFeature: String, CaseIterable, Identifiable, Codable, Sendable {
    case propertyCapture, presentation, estimates, construction, analysis, camera, assistants, precision, fieldVisits

    var id: String { rawValue }

    var label: String {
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

    var defaultOn: Bool {
        switch self {
        case .propertyCapture, .presentation, .estimates, .assistants, .precision: true
        case .construction, .analysis, .camera, .fieldVisits: false
        }
    }
}

struct StudioFeatureFlags: Equatable, Sendable {
    var flags: [String: Bool] = [:]

    func isOn(_ f: StudioFeature) -> Bool { flags[f.rawValue] ?? f.defaultOn }

    static func parse(_ raw: Any?) -> StudioFeatureFlags {
        var flags: [String: Bool] = [:]
        if let map = raw as? [String: Any] {
            for (k, v) in map { if let b = v as? Bool { flags[k] = b } }
        }
        return StudioFeatureFlags(flags: flags)
    }
}

import Foundation
import Testing
@testable import LandscapeLogicsCore

@Suite struct StudioFeaturesTests {
    /// The same groups, names and defaults as Studio's FEATURES (packages/studio/src/app/features.ts) on Windows and the web.
    @Test func matchesStudioOnWindowsAndTheWeb() {
        let expected: [(String, String, Bool)] = [
            ("propertyCapture", "Property capture", true),
            ("presentation", "Presentation", true),
            ("estimates", "Estimates & proposals", true),
            ("construction", "Construction plans", false),
            ("analysis", "Site analysis", false),
            ("camera", "Advanced camera", false),
            ("assistants", "AI assistants", true),
            ("precision", "Precision drawing aids", true),
            ("fieldVisits", "Field visits", false),
        ]
        #expect(StudioFeature.allCases.map { ($0.rawValue) } == expected.map(\.0))
        for (f, e) in zip(StudioFeature.allCases, expected) {
            #expect(f.label == e.1)
            #expect(f.defaultOn == e.2, "\(f.rawValue) default")
        }
    }

    @Test func choicesOverrideDefaultsAndRoundTripAsJSON() {
        var flags = StudioFeatureFlags()
        #expect(flags.isOn(.estimates) && !flags.isOn(.construction))
        #expect(flags.onCount == 5)
        #expect(flags.isOn(.precision))
        flags.set(.construction, true)
        flags.set(.estimates, false)
        let back = StudioFeatureFlags(json: flags.json)
        #expect(back == flags)
        #expect(back.isOn(.construction) && !back.isOn(.estimates))
        #expect(flags.json == #"{"construction":true,"estimates":false}"#)
    }

    @Test func readsStudioShapedJSONAndIgnoresUnknownKeys() {
        let flags = StudioFeatureFlags(json: #"{"camera":true,"somethingNew":true,"analysis":"yes"}"#)
        #expect(flags.isOn(.camera))
        #expect(!flags.isOn(.analysis), "non-boolean values fall back to the default")
        #expect(StudioFeatureFlags(json: "not json") == StudioFeatureFlags())
    }

    @Test func showEverythingAndTurnedOff() {
        #expect(StudioFeatureFlags.allOn.onCount == StudioFeature.allCases.count)
        var now = StudioFeatureFlags.allOn
        now.set(.presentation, false)
        now.set(.camera, false)
        #expect(now.turnedOff(since: .allOn) == [.presentation, .camera])
        #expect(StudioFeatureFlags.allOn.turnedOff(since: now).isEmpty)
    }
}

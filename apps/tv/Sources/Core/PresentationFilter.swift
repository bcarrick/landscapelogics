import Foundation

/// Client Presentation Mode hides internal pipeline chrome, margins, private notes and lead workflow.
enum PresentationFilter {
    struct StudioChrome: Equatable, Sendable {
        var showPipeline: Bool
        var showInternalNotes: Bool
        var showMargins: Bool
        var showLeadInbox: Bool
        var showPrivateClientNotes: Bool
        var showEstimateInternals: Bool
    }

    static func chrome(presentationMode: Bool) -> StudioChrome {
        if presentationMode {
            return StudioChrome(
                showPipeline: false,
                showInternalNotes: false,
                showMargins: false,
                showLeadInbox: false,
                showPrivateClientNotes: false,
                showEstimateInternals: false
            )
        }
        return StudioChrome(
            showPipeline: true,
            showInternalNotes: true,
            showMargins: true,
            showLeadInbox: true,
            showPrivateClientNotes: true,
            showEstimateInternals: true
        )
    }

    static func visibleNotes(clientNotes: String, internalNotes: String, presentationMode: Bool) -> String {
        presentationMode ? clientNotes : [clientNotes, internalNotes].filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func visibleRequirements(_ requirements: String, presentationMode: Bool) -> String {
        requirements
    }
}

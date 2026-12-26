// Help > Keyboard Shortcuts: every shortcut this app has, as the web app lists its own (Keyboard shortcuts there).
// Keep it to what the code really does: the menus, the plan's keys (PlanView keyDown) and the 3D camera's keys.

import SwiftUI

struct KeyboardShortcutsView: View {
    static let windowID = "keyboard-shortcuts"

    private struct Group: Identifiable {
        let title: String
        let rows: [(String, String)]
        var id: String { title }
    }

    private let groups: [Group] = [
        Group(title: "Files and windows", rows: [
            ("⌘N", "New design"), ("⌘O", "Open a design"), ("⌘S", "Save"), ("⌘Z  ⇧⌘Z", "Undo, redo"),
            ("⇧⌘P", "Projects & CRM Pipeline"), ("⌥⌘N", "Capture property from an address"), ("⌘/", "These shortcuts"),
        ]),
        Group(title: "Design", rows: [
            ("⌘1  ⌘2  ⌘3", "Plan, Split, 3D"), ("⌘0", "Fit the site in the plan"),
            ("⇧⌘B", "Branded client proposal PDF"), ("⇧⌘E", "Export 3D model"),
        ]),
        Group(title: "Plan", rows: [
            ("Delete", "Delete the selection"), ("Esc", "Stop drawing and go back to Select"),
            ("Return", "Finish a line, wall or shape"), ("Double-click", "Finish drawing, or add a point to an edge"),
            ("⌥-click", "Remove a corner, or pick between overlapping objects"), ("Tab  ⇧Tab", "Next or previous overlapping object"),
            ("Shift while drawing", "Lock angles to 15° steps"), ("⌥ while drawing", "Turn snapping off"),
        ]),
        Group(title: "3D view", rows: [
            ("F", "Frame the design"), ("W A S D or arrows", "Walk or fly"), ("Shift", "Run, or fly faster"),
            ("E or Space  Q or C", "Fly up, fly down"), ("Esc", "Back to orbiting"),
        ]),
        Group(title: "Construction documents", rows: [("⌘E", "Export PDF")]),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(groups) { g in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(g.title).font(.headline)
                        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 5) {
                            ForEach(Array(g.rows.enumerated()), id: \.offset) { _, row in
                                GridRow {
                                    Text(row.0)
                                        .font(.system(.callout, design: .rounded).weight(.semibold))
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(RoundedRectangle(cornerRadius: 5).fill(.quaternary))
                                        .gridColumnAlignment(.trailing)
                                    Text(row.1).font(.callout)
                                }
                            }
                        }
                    }
                }
            }
            .padding(22)
        }
        .frame(width: 460, height: 560)
    }
}

/// Help > Keyboard Shortcuts.
struct KeyboardShortcutsCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    var body: some Commands {
        CommandGroup(before: .help) {
            Button("Keyboard Shortcuts") { openWindow(id: KeyboardShortcutsView.windowID) }
                .keyboardShortcut("/", modifiers: .command)
            Divider()
        }
    }
}

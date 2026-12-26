// First-use tool tips: maps the editor's tool to a tip id and shows the card over the plan.

import LandscapeLogicsCore
import SwiftUI

extension EditorModel {
    /// The tip that applies to the current tool and selection.
    var tipKey: TipKey? {
        var c = TipContext()
        switch tool {
        case .select:
            c.selectTool = true
            c.selectionCount = selection == nil ? 0 : 1
        case .rectangle(let kind):
            c.drawingObject = kind.rawValue
            switch shapeMode {
            case .rectangle: c.method = [.pool, .pond, .stream].contains(kind) ? "line" : "rect"
            case .circle: c.method = "circle"
            case .curve: c.method = "curve"
            case .freehand: c.method = "freehand"
            }
        case .carve: c.tool = "carve"
        case .guide: c.tool = "guide"
        case .measure: c.tool = "measure"
        case .score: c.tool = "score"
        case .gate: c.tool = "gate"
        case .deckStair: c.tool = "deck-stair"
        case .stairs: c.tool = "stairs"
        case .measure3D: c.tool = "measure3d"
        case .wall(let kind):
            c.drawingObject = kind.rawValue
            c.method = "line"
        case .terrainLine:
            c.drawingObject = "terrainLine"
            c.method = "line"
        case .stringLights:
            c.drawingObject = "stringLights"
            c.method = "line"
        case .road:
            c.drawingObject = "road"
            c.method = "line"
        case .plant: c.placing = "plant"
        case .item: c.placing = "item"
        case .sculpt: c.sculpting = true
        case .paint: c.tool = "terrain-paint"
        case .terrainPoint: c.tool = "terrain-point"
        case .section: c.tool = "section"
        case .calibrate: c.tool = "background-scale"
        case .arc: break
        case .markup(let k):
            switch k {
            case .line, .arrow, .irrigationPipe: c.tool = "markup-line"
            case .dimension, .text, .callout, .symbol: c.tool = k.rawValue
            case .cloud, .rect: c.method = "rect"
            case .circle: c.method = "circle"
            case .sprinkler, .irrigationValve: break
            }
        }
        return ToolTips.tipKey(for: c)
    }
}

struct TipCoach: View {
    let model: EditorModel
    @AppStorage(ToolTips.storageKey) private var stored = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: TipKey?
    @State private var toast = false

    private var state: TipState { TipState(json: stored) }

    var body: some View {
        VStack(spacing: 8) {
            if let shown, let tip = ToolTips.card(for: shown) { card(tip) }
            if toast { offToast }
        }
        .padding(.top, 10)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: shown)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: toast)
        // Clicking a shape clears and resets the selection in one event; wait for the
        // tool and selection to settle so a passing state doesn't close the card.
        .task(id: model.tipKey) {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            update()
        }
    }

    private func update() {
        let key = model.tipKey
        if key != shown { shown = nil }
        guard let key, shown == nil else { return }
        var s = state
        guard !s.off, !s.hasSeen(key.id), let tip = ToolTips.card(for: key) else { return }
        s.markSeen(key.id)
        stored = s.json
        shown = key
        AccessibilityNotification.Announcement("Tip: \(tip.title). \(tip.body)").post()
    }

    /// Return finishes shapes in the plan, so Got it only takes it when the tool doesn't use it.
    private var returnIsFree: Bool {
        if model.tool.isPolyline { return false }
        if case .rectangle = model.tool { return false }
        return true
    }

    private func card(_ tip: Tip) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lightbulb")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(LandscapeLogicsStyle.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(tip.title).font(.headline)
                    Spacer()
                    Button { shown = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Close tip")
                }
                Text(MacKeys.body(tip.body)).font(.callout).fixedSize(horizontal: false, vertical: true)
                if !tip.keys.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(tip.keys.enumerated()), id: \.offset) { _, key in
                            HStack(spacing: 6) {
                                Text(MacKeys.format(key.0))
                                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                                    .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(.primary.opacity(0.18)) }
                                Text(key.1).font(.callout)
                            }
                        }
                    }
                }
                HStack {
                    Button("Turn Off Tips", action: turnOff).buttonStyle(.link).font(.caption)
                    Spacer()
                    if returnIsFree {
                        Button("Got It") { shown = nil }.keyboardShortcut(.defaultAction).controlSize(.small)
                    } else {
                        Button("Got It") { shown = nil }.controlSize(.small)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 340)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.12)) }
        .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
        .focusable(false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tip: \(tip.title)")
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private var offToast: some View {
        HStack(spacing: 10) {
            Text("Tool tips are off. Turn them back on in Settings.").font(.callout)
            Button("Undo") {
                var s = state
                s.off = false
                stored = s.json
                toast = false
            }
            .buttonStyle(.link)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .transition(.opacity)
        .task {
            try? await Task.sleep(for: .seconds(6))
            toast = false
        }
    }

    private func turnOff() {
        var s = state
        s.off = true
        stored = s.json
        shown = nil
        toast = true
    }
}

/// Settings → Tool tips.
struct ToolTipsSettings: View {
    @AppStorage(ToolTips.storageKey) private var stored = ""
    @State private var confirmed = false

    var body: some View {
        Section("Tool Tips") {
            Toggle("Show tool tips", isOn: Binding(get: { !TipState(json: stored).off }, set: { on in
                var s = TipState(json: stored)
                s.off = !on
                stored = s.json
            }))
            HStack {
                Button("Show All Tips Again") {
                    stored = TipState().json
                    confirmed = true
                }
                if confirmed {
                    Text("All tips will show again.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

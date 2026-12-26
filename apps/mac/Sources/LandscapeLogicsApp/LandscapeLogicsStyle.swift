import AppKit
import LandscapeLogicsCore
import SwiftUI

struct NativeStudioPalette {
    let appearance: NSAppearance.Name
    let colorScheme: ColorScheme
    let background: Color
    let panel: Color
    let panelRaised: Color
    let panelSubtle: Color
    let bar: Color
    let text: Color
    let secondaryText: Color
    let accent: Color
    let accentFill: Color
    let onAccent: Color
    let border: Color

    init(_ theme: StudioTheme) {
        let colors: (appearance: NSAppearance.Name, scheme: ColorScheme, values: [String: String])
        switch theme {
        case .dark:
            colors = (.darkAqua, .dark, [
                "bg": "#151619", "panel": "#1D1F23", "raised": "#25282E", "subtle": "#2E323A",
                "bar": "#1A1C20", "text": "#EEF1F5", "text2": "#A5AEB9", "accent": "#A6CBB0",
                "accentFill": "#325E4A", "onAccent": "#FFFFFF", "border": "#3C3F44",
            ])
        case .light:
            colors = (.aqua, .light, [
                "bg": "#EDF1F7", "panel": "#FFFFFF", "raised": "#F3F6FA", "subtle": "#DEE6F1",
                "bar": "#F9FBFF", "text": "#11223D", "text2": "#354866", "accent": "#143F9E",
                "accentFill": "#174FC1", "onAccent": "#FFFFFF", "border": "#CAD3DF",
            ])
        case .blueprint:
            colors = (.darkAqua, .dark, [
                "bg": "#081529", "panel": "#10223A", "raised": "#182F4A", "subtle": "#233F5B",
                "bar": "#0B1B30", "text": "#F1F8FF", "text2": "#C5DCEE", "accent": "#8DE5FF",
                "accentFill": "#72DBFA", "onAccent": "#09253E", "border": "#49657B",
            ])
        case .terracotta:
            colors = (.aqua, .light, [
                "bg": "#F4EADC", "panel": "#FFFBF3", "raised": "#F5EADE", "subtle": "#EAD8C7",
                "bar": "#FAF2E6", "text": "#35251F", "text2": "#584237", "accent": "#84351F",
                "accentFill": "#973F27", "onAccent": "#FFFAF2", "border": "#C9B8AA",
            ])
        case .dusk:
            colors = (.darkAqua, .dark, [
                "bg": "#1A1225", "panel": "#291D37", "raised": "#342542", "subtle": "#493554",
                "bar": "#21172E", "text": "#FFF4FF", "text2": "#E2CDE8", "accent": "#F8BCE9",
                "accentFill": "#EDABDF", "onAccent": "#36152F", "border": "#705B79",
            ])
        case .signal:
            colors = (.darkAqua, .dark, [
                "bg": "#080808", "panel": "#121212", "raised": "#1D1D1D", "subtle": "#303030",
                "bar": "#000000", "text": "#FFFFFF", "text2": "#F4F4F4", "accent": "#FFEA70",
                "accentFill": "#FFE24A", "onAccent": "#101010", "border": "#838383",
            ])
        }
        appearance = colors.appearance
        colorScheme = colors.scheme
        background = Self.color(colors.values["bg"]!)
        panel = Self.color(colors.values["panel"]!)
        panelRaised = Self.color(colors.values["raised"]!)
        panelSubtle = Self.color(colors.values["subtle"]!)
        bar = Self.color(colors.values["bar"]!)
        text = Self.color(colors.values["text"]!)
        secondaryText = Self.color(colors.values["text2"]!)
        accent = Self.color(colors.values["accent"]!)
        accentFill = Self.color(colors.values["accentFill"]!)
        onAccent = Self.color(colors.values["onAccent"]!)
        border = Self.color(colors.values["border"]!)
    }

    private static func color(_ hex: String) -> Color {
        Color(nsColor: NSColor(hex: hex))
    }
}

enum LandscapeLogicsStyle {
    @MainActor static var palette: NativeStudioPalette { NativeStudioPalette(StudioAppearanceStore.shared.theme) }
    @MainActor static var accent: Color { palette.accent }
    @MainActor static var accentFill: Color { palette.accentFill }
    @MainActor static var onAccent: Color { palette.onAccent }
    @MainActor static var background: Color { palette.background }
    @MainActor static var surface: Color { palette.panel }
    @MainActor static var raisedSurface: Color { palette.panelRaised }
    @MainActor static var subtleSurface: Color { palette.panelSubtle }
    @MainActor static var bar: Color { palette.bar }
    @MainActor static var border: Color { palette.border }
}

/// A compact, persistent header that keeps viewport actions off the drawing surface.
struct WorkspaceHeader<Actions: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 8) {
            Label {
                Text(title)
                    .lineLimit(1)
                    .foregroundStyle(.primary)
            } icon: {
                Image(systemName: symbol)
                    .foregroundStyle(LandscapeLogicsStyle.accent)
            }
            .font(.system(size: 12, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            actions()
        }
        .padding(.horizontal, 12)
        .frame(height: 42)
        .background(LandscapeLogicsStyle.bar)
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct WorkspaceIconButton: View {
    let title: String
    let symbol: String
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovered && isEnabled ? LandscapeLogicsStyle.accent : .secondary)
                .frame(width: 28, height: 28)
                .background(
                    LandscapeLogicsStyle.accent.opacity(hovered && isEnabled ? 0.12 : 0),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .onHover { hovered = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
        .accessibilityLabel(title)
        .help(title)
    }
}

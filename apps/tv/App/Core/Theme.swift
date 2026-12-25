// The Landscape Logics look at ten feet: brand colors, dark botanical glass, focus rings and type sizes.

import GroundworkCore
import ShowroomKit
import SwiftUI

enum Brand {
    static let lime = Color(red: 0xB6 / 255, green: 0xF2 / 255, blue: 0x3A / 255)
    static let emerald = Color(red: 0x19 / 255, green: 0xC3 / 255, blue: 0x7D / 255)
    static let teal = Color(red: 0x0B / 255, green: 0x9F / 255, blue: 0xC4 / 255)
    static let leaf = Color(red: 0xFF / 255, green: 0xE1 / 255, blue: 0x4D / 255)
    static let ink = Color(red: 0x0E / 255, green: 0x2A / 255, blue: 0x22 / 255)
    static let night = Color(red: 0.022, green: 0.062, blue: 0.050)
    /// The blue unread dot, the same meaning as on the Mac and web.
    static let unread = Color(red: 0.20, green: 0.56, blue: 1.0)
    static let sweep = LinearGradient(stops: [.init(color: lime, location: 0), .init(color: emerald, location: 0.55), .init(color: teal, location: 1)],
                                      startPoint: .topLeading, endPoint: .bottomTrailing)
    static let spring = Animation.spring(response: 0.34, dampingFraction: 0.76)
    static let edge: CGFloat = 80
}

extension Color {
    init(hex: String) {
        let n = UInt32(hex.dropFirst(hex.hasPrefix("#") ? 1 : 0), radix: 16) ?? 0x9A9A9A
        self.init(red: Double((n >> 16) & 255) / 255, green: Double((n >> 8) & 255) / 255, blue: Double(n & 255) / 255)
    }
}

extension Font {
    static let hero = Font.system(size: 76, weight: .bold)
    static let screen = Font.system(size: 52, weight: .bold)
    static let shelf = Font.system(size: 34, weight: .semibold)
    static let cardTitle = Font.system(size: 29, weight: .semibold)
    static let read = Font.system(size: 29, weight: .regular)
    static let small = Font.system(size: 25, weight: .medium)
    static let eyebrow = Font.system(size: 23, weight: .bold)
}

/// Deep green depth behind every screen.
struct BotanicalBackground: View {
    var body: some View {
        ZStack {
            Brand.night
            RadialGradient(colors: [Brand.emerald.opacity(0.20), .clear], center: .init(x: 0.08, y: 0.0), startRadius: 0, endRadius: 1150)
            RadialGradient(colors: [Brand.teal.opacity(0.16), .clear], center: .init(x: 1.0, y: 0.9), startRadius: 0, endRadius: 1100)
        }
        .ignoresSafeArea()
    }
}

struct Glass: ViewModifier {
    var radius: CGFloat = 28
    var tint = 0.52
    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.ultraThinMaterial)
                    .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(Brand.ink.opacity(tint)))
            }
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(LinearGradient(colors: [.white.opacity(0.26), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 1.5))
    }
}
extension View {
    func glass(_ radius: CGFloat = 28, tint: Double = 0.52) -> some View { modifier(Glass(radius: radius, tint: tint)) }
    /// Shelves and rows that hold focusable cards, so the remote can enter them from anywhere beside them.
    func shelfFocus() -> some View { focusSection() }
}

/// Text buttons: glass at rest, white with a lime ring in focus.
struct PillStyle: ButtonStyle {
    var selected = false
    var prominent = false
    func makeBody(configuration: Configuration) -> some View { PillBody(configuration: configuration, selected: selected, prominent: prominent) }

    private struct PillBody: View {
        let configuration: Configuration
        let selected: Bool, prominent: Bool
        @Environment(\.isFocused) private var focused
        @Environment(\.isEnabled) private var enabled
        var body: some View {
            configuration.label
                .font(.system(size: 28, weight: .semibold))
                .lineLimit(1)
                .foregroundStyle(focused || prominent || selected ? Brand.ink : .white)
                .padding(.horizontal, 32)
                .frame(minHeight: 66)
                .background {
                    Capsule().fill(focused ? AnyShapeStyle(.white) : prominent ? AnyShapeStyle(Brand.sweep) : selected ? AnyShapeStyle(Brand.lime) : AnyShapeStyle(.white.opacity(0.13)))
                }
                .overlay(Capsule().strokeBorder(focused ? Brand.lime : .white.opacity(selected || prominent ? 0 : 0.16), lineWidth: focused ? 5 : 1.5))
                .opacity(enabled ? 1 : 0.42)
                .scaleEffect(configuration.isPressed ? 0.97 : focused ? 1.07 : 1)
                .shadow(color: .black.opacity(focused ? 0.45 : 0), radius: 18, y: 12)
                .animation(Brand.spring, value: focused)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }
    }
}

/// Rows and panels you can select.
struct PanelStyle: ButtonStyle {
    var radius: CGFloat = 24
    var selected = false
    func makeBody(configuration: Configuration) -> some View { PanelBody(configuration: configuration, radius: radius, selected: selected) }
    private struct PanelBody: View {
        let configuration: Configuration
        let radius: CGFloat
        let selected: Bool
        @Environment(\.isFocused) private var focused
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(.white.opacity(focused ? 0.20 : selected ? 0.13 : 0.07)))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(focused ? Brand.lime : selected ? Brand.lime.opacity(0.55) : .white.opacity(0.10), lineWidth: focused ? 5 : 1.5))
                .scaleEffect(configuration.isPressed ? 0.985 : focused ? 1.025 : 1)
                .shadow(color: .black.opacity(focused ? 0.4 : 0), radius: 22, y: 14)
                .animation(Brand.spring, value: focused)
        }
    }
}

/// The lime ring drawn on a picture card in focus. Use inside a borderless button's label.
struct FocusRing: ViewModifier {
    var radius: CGFloat = 22
    @Environment(\.isFocused) private var focused
    func body(content: Content) -> some View {
        content.overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Brand.lime, lineWidth: 5).opacity(focused ? 1 : 0))
            .animation(Brand.spring, value: focused)
    }
}

/// Lets a section scroll away under the studio's header with a short fade, and spill everywhere else.
struct UnderHeader: View {
    var body: some View {
        VStack(spacing: 0) { LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 20); Rectangle() }
            .padding(.top, -20).padding([.horizontal, .bottom], -200)
    }
}

/// A small symbol and word that never wraps.
struct Tag: View {
    let text: String, symbol: String, color: Color
    var body: some View { HStack(spacing: 10) { Image(systemName: symbol); Text(text).lineLimit(1) }.font(.small).foregroundStyle(color).fixedSize() }
}

struct Eyebrow: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text.uppercased()).font(.eyebrow).kerning(2.4).foregroundStyle(Brand.lime) }
}

struct StageChip: View {
    let stage: ProjectStage
    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Color(hex: stage.hexColor)).frame(width: 14, height: 14)
            Text(stage.label).font(.system(size: 23, weight: .semibold)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18).padding(.vertical, 8)
        .background(Capsule().fill(.black.opacity(0.62)))
    }
}

struct UnreadBadge: View {
    var text = "New"
    var body: some View {
        Text(text).font(.system(size: 22, weight: .bold)).foregroundStyle(.white).fixedSize()
            .padding(.horizontal, 16).padding(.vertical, 7)
            .background(Capsule().fill(Brand.unread))
            .shadow(color: Brand.unread.opacity(0.6), radius: 10)
            .accessibilityLabel("Unread")
    }
}

struct LogoMark: View {
    var size: CGFloat = 64
    var body: some View { Image("Mark").resizable().interpolation(.high).frame(width: size, height: size).accessibilityHidden(true) }
}

struct Wordmark: View {
    var size: CGFloat = 56
    var body: some View {
        HStack(spacing: size * 0.3) {
            LogoMark(size: size)
            Text("Landscape Logics").font(.system(size: size * 0.62, weight: .bold)).foregroundStyle(.white).fixedSize()
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Landscape Logics")
    }
}

/// A calm message in place of a list that has nothing in it, or couldn't load.
struct Notice: View {
    var symbol: String
    var title: String
    var message: String
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: symbol).font(.system(size: 64, weight: .light)).foregroundStyle(Brand.sweep)
            Text(title).font(.shelf)
            Text(message).font(.read).foregroundStyle(.white.opacity(0.72)).multilineTextAlignment(.center).frame(maxWidth: 900)
        }
        .padding(60).frame(maxWidth: .infinity)
    }
}

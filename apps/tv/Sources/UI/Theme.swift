import SwiftUI

enum BrandTheme {
    static let lime = Color(hex: "#B6F23A")
    static let emerald = Color(hex: "#19C37D")
    static let teal = Color(hex: "#0B9FC4")
    static let leaf = Color(hex: "#FFE14D")
    static let ink = Color(hex: "#0E2A22")
    static let inkSoft = Color(hex: "#16382E")
    static let mist = Color.white.opacity(0.78)
    static let unread = Color(red: 0.20, green: 0.55, blue: 1.0)

    static var canvas: LinearGradient {
        LinearGradient(colors: [ink, Color(hex: "#0A1C28"), Color(hex: "#07141C")], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static var glass: some ShapeStyle {
        .ultraThinMaterial
    }
}

struct BotanicalBackground: View {
    var body: some View {
        ZStack {
            BrandTheme.canvas
            RadialGradient(colors: [BrandTheme.emerald.opacity(0.22), .clear], center: .topTrailing, startRadius: 40, endRadius: 900)
            RadialGradient(colors: [BrandTheme.teal.opacity(0.18), .clear], center: .bottomLeading, startRadius: 20, endRadius: 800)
        }
        .ignoresSafeArea()
    }
}

struct GlassCard<Content: View>: View {
    var focused: Bool = false
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(28)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(focused ? BrandTheme.lime : Color.white.opacity(0.12), lineWidth: focused ? 5 : 1)
            }
            .shadow(color: focused ? BrandTheme.lime.opacity(0.35) : .black.opacity(0.35), radius: focused ? 28 : 16, y: 10)
    }
}

struct FocusCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.spring(response: 0.32, dampingFraction: 0.78), value: configuration.isPressed)
            .hoverEffect(.highlight)
    }
}

struct TVSafeArea<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.padding(.horizontal, 80).padding(.vertical, 48)
    }
}

struct UnreadBadge: View {
    var count: Int
    var body: some View {
        if count > 0 {
            Text("\(count)")
                .font(.caption.weight(.bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(BrandTheme.unread, in: Capsule())
                .foregroundStyle(.white)
        }
    }
}

struct KPIChip: View {
    var title: String
    var value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.caption.weight(.semibold))
                .foregroundStyle(BrandTheme.mist)
            Text(value)
                .font(.title.weight(.bold))
                .foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

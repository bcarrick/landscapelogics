import LLTVCore
import SwiftUI

/// Landscape Logics tvOS 18+ Design System — dark botanical glass materials derived from `brand/`
/// (`#B6F23A` lime, `#19C37D` emerald, `#0B9FC4` teal, `#FFE14D` leaf, `#0E2A22` ink, `#151619` charcoal).
enum BotanicalTheme {
    static let lime = Color(hex: "#B6F23A")
    static let emerald = Color(hex: "#19C37D")
    static let teal = Color(hex: "#0B9FC4")
    static let leafGold = Color(hex: "#FFE14D")
    static let botanicalInk = Color(hex: "#0E2A22")

    static let background = Color(hex: "#0E1113")
    static let canvas = Color(hex: "#151619")
    static let surface = Color(hex: "#1B2023")
    static let surfaceRaised = Color(hex: "#232A2E")
    static let border = Color.white.opacity(0.12)

    static let sageAccent = Color(hex: "#A6CBB0")
    static let accentFill = Color(hex: "#285845")
    static let unreadBlue = Color(hex: "#4DABF7")
    static let warningAmber = Color(hex: "#FFD43B")
    static let approvalMint = Color(hex: "#63E6BE")

    static let textPrimary = Color(hex: "#F2F5F4")
    static let textSecondary = Color(hex: "#A5B0AC")
    static let textMuted = Color(hex: "#72807B")

    static let brandGradient = LinearGradient(
        colors: [lime, emerald, teal],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let ambientBackdrop = LinearGradient(
        colors: [
            Color(hex: "#0A1713"),
            Color(hex: "#0F1B1A"),
            Color(hex: "#0D1114"),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let heroScrim = LinearGradient(
        stops: [
            .init(color: Color.black.opacity(0.18), location: 0.0),
            .init(color: Color(hex: "#0A1412").opacity(0.65), location: 0.55),
            .init(color: Color(hex: "#0E1113").opacity(0.98), location: 1.0),
        ],
        startPoint: .top,
        endPoint: .bottom
    )

    /// Generous tvOS overscan-safe horizontal margin (90pt standard for 10-foot viewing).
    static let tvHorizontalPadding: CGFloat = 80
    static let tvVerticalPadding: CGFloat = 48
}

extension Color {
    init(hex: String, alpha: Double = 1.0) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("#") { cleaned.removeFirst() }
        var value: UInt64 = 0x8E928C
        if cleaned.count == 6 {
            Scanner(string: cleaned).scanHexInt64(&value)
        }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

/// Vector-drawn Landscape Logics mark (white L + yellow leaf on lime-emerald-teal tile) for crisp 4K display.
struct BrandMarkView: View {
    var size: CGFloat = 64

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.23, style: .continuous)
                .fill(BotanicalTheme.brandGradient)
            Canvas { ctx, canvasSize in
                let sx = canvasSize.width / 1024
                let sy = canvasSize.height / 1024
                var lPath = Path()
                lPath.move(to: CGPoint(x: 308 * sx, y: 300 * sy))
                lPath.addArc(center: CGPoint(x: 372 * sx, y: 300 * sy), radius: 64 * sx, startAngle: .radians(.pi), endAngle: .radians(0), clockwise: false)
                lPath.addLine(to: CGPoint(x: 436 * sx, y: 626 * sy))
                lPath.addLine(to: CGPoint(x: 720 * sx, y: 626 * sy))
                lPath.addArc(center: CGPoint(x: 720 * sx, y: 690 * sy), radius: 64 * sx, startAngle: .radians(-.pi / 2), endAngle: .radians(.pi / 2), clockwise: false)
                lPath.addLine(to: CGPoint(x: 372 * sx, y: 754 * sy))
                lPath.addArc(center: CGPoint(x: 372 * sx, y: 690 * sy), radius: 64 * sx, startAngle: .radians(.pi / 2), endAngle: .radians(.pi), clockwise: false)
                lPath.closeSubpath()
                ctx.fill(lPath, with: .color(.white))

                var leaf = Path()
                leaf.move(to: CGPoint(x: 488 * sx, y: 590 * sy))
                leaf.addQuadCurve(to: CGPoint(x: 726 * sx, y: 352 * sy), control: CGPoint(x: 488 * sx, y: 352 * sy))
                leaf.addQuadCurve(to: CGPoint(x: 488 * sx, y: 590 * sy), control: CGPoint(x: 726 * sx, y: 590 * sy))
                leaf.closeSubpath()
                ctx.fill(leaf, with: .color(BotanicalTheme.leafGold))
            }
        }
        .frame(width: size, height: size)
        .shadow(color: BotanicalTheme.emerald.opacity(0.32), radius: size * 0.18, y: size * 0.08)
    }
}

/// Layered dark botanical glass panel optimized for 10-foot contrast and zero clipping.
struct BotanicalGlassModifier: ViewModifier {
    var cornerRadius: CGFloat = 24
    var tint: Color = BotanicalTheme.surface

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(tint.opacity(0.84))
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial.opacity(0.45))
                }
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(BotanicalTheme.border, lineWidth: 1.5)
            )
    }
}

extension View {
    func botanicalGlass(cornerRadius: CGFloat = 24, tint: Color = BotanicalTheme.surface) -> some View {
        modifier(BotanicalGlassModifier(cornerRadius: cornerRadius, tint: tint))
    }
}

/// Crisp status pill matching Landscape Logics stage colors.
struct StagePill: View {
    let stage: ProjectStage

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: stage.symbol)
                .font(.system(size: 16, weight: .semibold))
            Text(stage.label)
                .font(.system(size: 18, weight: .semibold))
        }
        .foregroundStyle(Color(hex: stage.hexColor))
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color(hex: stage.hexColor).opacity(0.18), in: Capsule())
        .overlay(Capsule().strokeBorder(Color(hex: stage.hexColor).opacity(0.45), lineWidth: 1))
    }
}

/// Blue unread dot matching `apps/mac` and `apps/web` for unread Field visits & website leads.
struct UnreadBlueBadge: View {
    var label: String? = nil

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(BotanicalTheme.unreadBlue)
                .frame(width: 12, height: 12)
                .shadow(color: BotanicalTheme.unreadBlue.opacity(0.8), radius: 6)
            if let label {
                Text(label)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .padding(.horizontal, label == nil ? 0 : 12)
        .padding(.vertical, label == nil ? 0 : 5)
        .background(label == nil ? Color.clear : BotanicalTheme.unreadBlue.opacity(0.24), in: Capsule())
    }
}

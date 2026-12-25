// The few AppKit names the Mac's scene and plan code uses, on UIKit.

// RealityKit re-exports simd, so the copied files don't import it themselves.
@_exported import simd
import UIKit

typealias NSColor = UIColor
typealias NSFont = UIFont

enum ShimColorSpace { case sRGB }

extension UIColor {
    convenience init(srgbRed r: CGFloat, green g: CGFloat, blue b: CGFloat, alpha a: CGFloat) { self.init(red: r, green: g, blue: b, alpha: a) }

    private var parts: (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b, a)
    }
    var redComponent: CGFloat { min(1, max(0, parts.r)) }
    var greenComponent: CGFloat { min(1, max(0, parts.g)) }
    var blueComponent: CGFloat { min(1, max(0, parts.b)) }
    var alphaComponent: CGFloat { parts.a }
    func usingColorSpace(_ space: ShimColorSpace) -> UIColor? { self }
    static var controlAccentColor: UIColor { UIColor(red: 0.71, green: 0.95, blue: 0.23, alpha: 1) }

    var hexString: String {
        String(format: "#%02x%02x%02x", Int((redComponent * 255).rounded()), Int((greenComponent * 255).rounded()), Int((blueComponent * 255).rounded()))
    }
}

struct NSImage {
    private let image: UIImage
    init?(data: Data) {
        guard let image = UIImage(data: data) else { return nil }
        self.image = image
    }
    func cgImage(forProposedRect: Any?, context: Any?, hints: Any?) -> CGImage? { image.cgImage }
}

extension NSAttributedString {
    /// Draws in a context whose y axis points up, as the Mac's plan does, with the text the right way up.
    func drawUpright(in ctx: CGContext, at p: CGPoint) {
        ctx.saveGState()
        ctx.translateBy(x: p.x, y: p.y + size().height)
        ctx.scaleBy(x: 1, y: -1)
        UIGraphicsPushContext(ctx)
        draw(at: .zero)
        UIGraphicsPopContext()
        ctx.restoreGState()
    }
}

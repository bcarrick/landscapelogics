// The Siri Remote on a full screen viewer: swipes to pan or scrub, the click pad's edges, Select, and Play/Pause.
// Back is left alone, so it always leaves the viewer.

import SwiftUI
import UIKit

enum RemoteMove { case up, down, left, right }

struct RemoteSurface: UIViewRepresentable {
    var label: String
    /// A swipe's movement since the last call, in points of a 1920-wide screen.
    var onSwipe: (CGSize) -> Void = { _ in }
    var onSwipeEnd: (CGSize) -> Void = { _ in }
    var onMove: (RemoteMove) -> Void = { _ in }
    var onSelect: () -> Void = {}
    var onHold: (() -> Void)?
    var onPlayPause: () -> Void = {}

    func makeUIView(context: Context) -> Surface { Surface() }
    func updateUIView(_ v: Surface, context: Context) { v.actions = self; v.accessibilityLabel = label }

    final class Surface: UIView {
        var actions: RemoteSurface?
        private var last = CGPoint.zero
        private var repeater: Timer?

        override init(frame: CGRect) {
            super.init(frame: frame)
            isAccessibilityElement = true
            accessibilityIdentifier = "viewer"
            accessibilityTraits = .allowsDirectInteraction
            let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
            pan.allowedTouchTypes = [UITouch.TouchType.indirect.rawValue as NSNumber]
            addGestureRecognizer(pan)
            for (type, action) in [(UIPress.PressType.select, #selector(selected)), (.playPause, #selector(played))] {
                let tap = UITapGestureRecognizer(target: self, action: action)
                tap.allowedPressTypes = [type.rawValue as NSNumber]
                addGestureRecognizer(tap)
            }
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(held))
            hold.allowedPressTypes = [UIPress.PressType.select.rawValue as NSNumber]
            addGestureRecognizer(hold)
        }
        required init?(coder: NSCoder) { fatalError("made in code") }
        override var canBecomeFocused: Bool { true }

        @objc private func panned(_ g: UIPanGestureRecognizer) {
            let at = g.translation(in: self)
            switch g.state {
            case .began: last = .zero
            case .changed: actions?.onSwipe(CGSize(width: at.x - last.x, height: at.y - last.y)); last = at
            case .ended, .cancelled: let v = g.velocity(in: self); actions?.onSwipeEnd(CGSize(width: v.x, height: v.y))
            default: break
            }
        }
        @objc private func selected() { actions?.onSelect() }
        @objc private func played() { actions?.onPlayPause() }
        @objc private func held(_ g: UILongPressGestureRecognizer) { if g.state == .began { actions?.onHold?() } }

        private static func move(_ p: UIPress) -> RemoteMove? {
            switch p.type { case .upArrow: .up; case .downArrow: .down; case .leftArrow: .left; case .rightArrow: .right; default: nil }
        }
        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard let m = presses.lazy.compactMap(Self.move).first else { return super.pressesBegan(presses, with: event) }
            actions?.onMove(m)
            repeater?.invalidate()
            repeater = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self, start = Date()] _ in
                MainActor.assumeIsolated { if Date().timeIntervalSince(start) > 0.4 { self?.actions?.onMove(m) } }
            }
        }
        private func stop() { repeater?.invalidate(); repeater = nil }
        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            stop()
            if presses.lazy.compactMap(Self.move).first == nil { super.pressesEnded(presses, with: event) }
        }
        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) { stop(); super.pressesCancelled(presses, with: event) }
        override func willMove(toWindow w: UIWindow?) { super.willMove(toWindow: w); if w == nil { stop() } }
    }
}

/// What the remote does on this screen, along the bottom, fading once it's been read.
struct RemoteHints: View {
    struct Hint: Hashable { var symbol: String; var text: String }
    let hints: [Hint]
    init(_ hints: [(String, String)]) { self.hints = hints.map { Hint(symbol: $0.0, text: $0.1) } }
    var body: some View {
        HStack(spacing: 40) {
            ForEach(hints, id: \.self) { h in
                HStack(spacing: 14) {
                    Image(systemName: h.symbol).font(.system(size: 27, weight: .semibold)).foregroundStyle(Brand.lime)
                    Text(h.text).font(.small).fixedSize()
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 36).padding(.vertical, 18)
        .glass(40, tint: 0.62)
    }
}

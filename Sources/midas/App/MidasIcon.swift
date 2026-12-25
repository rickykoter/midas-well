import AppKit

/// The menu bar hand with a gold fingertip. The hand is a template image, so
/// macOS colours it to suit the menu bar; the gold tip is a picture of its own
/// laid over it, since a template image has no colours.
final class MidasIcon {
    private static let symbol = NSImage(systemSymbolName: "hand.point.up.left.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 15, weight: .regular)) ?? NSImage()

    private static let hand: NSImage = {
        let image = part(tip: false)
        image.isTemplate = true
        image.accessibilityDescription = "Midas Well"
        return image
    }()

    private let tip = TipView(image: MidasIcon.part(tip: true))

    /// Shows the hand on the button.
    func show(on button: NSStatusBarButton) {
        button.image = MidasIcon.hand
        if tip.superview == nil {
            // Both pictures are the same size and centred, so they line up.
            tip.frame = button.bounds
            tip.autoresizingMask = [.width, .height]
            button.addSubview(tip)
        }
        tip.isHidden = false
    }

    /// Shows another symbol, such as a warning, without the gold.
    func show(symbol: String, on button: NSStatusBarButton) {
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: "Midas Well")
        button.image?.isTemplate = true
        tip.isHidden = true
    }

    /// The fingertip in gold, or the hand without it.
    private static func part(tip: Bool) -> NSImage {
        NSImage(size: symbol.size, flipped: false) { r in
            func at(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: r.minX + x * r.width, y: r.minY + y * r.height) }
            // A cut straight across the finger; the tip is above it.
            let side = NSBezierPath()
            let edge: CGFloat = tip ? 2 : -2
            side.move(to: at(-1, 0.29))
            side.line(to: at(2, 1.16))
            side.line(to: at(2, edge))
            side.line(to: at(-1, edge))
            side.close()
            side.addClip()
            symbol.draw(in: r)
            if tip {
                NSColor(srgbRed: 0.96, green: 0.69, blue: 0.05, alpha: 1).setFill()
                r.fill(using: .sourceAtop)
            }
            return true
        }
    }
}

/// Draws the tip in the middle of the button, and lets clicks through to it.
private final class TipView: NSView {
    private let image: NSImage

    init(image: NSImage) {
        self.image = image
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        image.draw(in: NSRect(x: bounds.midX - image.size.width / 2, y: bounds.midY - image.size.height / 2,
                              width: image.size.width, height: image.size.height))
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

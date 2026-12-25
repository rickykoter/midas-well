import AppKit
import CoreGraphics
import Foundation

/// Shows what a touch did, on a click-through window over the panel, since a
/// touch screen has no pointer to watch: a ripple where a click lands, and a
/// short fading streak behind a finger that moves (a scroll, swipe or drag).
final class TouchFeedback {
    /// The touch screen; nil while it is unplugged.
    var display: CGDirectDisplayID?
    private var window: NSWindow?
    /// Where each finger landed, and where its streak has reached.
    private var fingers: [Int: (start: CGPoint, last: CGPoint, moving: Bool)] = [:]
    /// Travel before a finger counts as moving, so a tap draws no streak.
    var moveThreshold: CGFloat = 8
    var enabled = true

    private func screenFrame() -> NSRect? {
        guard let display else { return nil }
        return NSScreen.screens.first {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display
        }?.frame
    }

    private func overlay() -> CALayer? {
        guard let frame = screenFrame() else { return nil }
        if let w = window {
            if w.frame != frame { w.setFrame(frame, display: false) }
            return w.contentView?.layer
        }
        let w = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.level = .statusBar
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        w.isReleasedWhenClosed = false
        w.contentView?.wantsLayer = true
        w.orderFrontRegardless()
        window = w
        return w.contentView?.layer
    }

    private func local(_ p: CGPoint) -> CGPoint {
        let b = display.map { CGDisplayBounds($0) } ?? .zero
        return CGPoint(x: p.x - b.minX, y: b.height - (p.y - b.minY))
    }

    /// Call with each frame's contacts, in global display coordinates.
    func frame(_ contacts: [Contact]) {
        guard enabled else { fingers = [:]; return }
        var next: [Int: (start: CGPoint, last: CGPoint, moving: Bool)] = [:]
        for c in contacts {
            guard var f = fingers[c.id] else {
                next[c.id] = (c.point, c.point, false)
                continue
            }
            if !f.moving && hypot(c.point.x - f.start.x, c.point.y - f.start.y) > moveThreshold { f.moving = true }
            if f.moving && c.point != f.last {
                streak(from: f.last, to: c.point)
                f.last = c.point
            }
            next[c.id] = f
        }
        fingers = next
    }

    /// One piece of a finger's streak; it fades out on its own.
    private func streak(from a: CGPoint, to b: CGPoint) {
        guard let root = overlay() else { return }
        let path = CGMutablePath()
        path.move(to: local(a))
        path.addLine(to: local(b))
        let seg = CAShapeLayer()
        seg.path = path
        seg.strokeColor = NSColor(white: 1, alpha: 0.55).cgColor
        seg.lineWidth = 10
        seg.lineCap = .round
        seg.shadowColor = NSColor.black.cgColor
        seg.shadowOpacity = 0.35
        seg.shadowRadius = 1.5
        seg.shadowOffset = .zero
        seg.opacity = 0
        fade(seg, in: root, duration: 0.25, from: 1, scale: nil)
    }

    /// A ripple where a click (or right click) was sent.
    func click(at p: CGPoint) {
        guard enabled, let root = overlay() else { return }
        let r: CGFloat = 22, c = local(p)
        let ring = CAShapeLayer()
        ring.frame = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        ring.path = CGPath(ellipseIn: CGRect(x: 0, y: 0, width: 2 * r, height: 2 * r), transform: nil)
        ring.fillColor = NSColor(white: 0.5, alpha: 0.3).cgColor
        ring.strokeColor = NSColor(white: 1, alpha: 0.9).cgColor
        ring.lineWidth = 2
        ring.shadowColor = NSColor.black.cgColor
        ring.shadowOpacity = 0.5
        ring.shadowRadius = 1.5
        ring.shadowOffset = .zero
        ring.opacity = 0
        fade(ring, in: root, duration: 0.4, from: 0.9, scale: (0.6, 1.4))
    }

    private func fade(_ layer: CALayer, in root: CALayer, duration: Double, from: Float, scale: (CGFloat, CGFloat)?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        root.addSublayer(layer)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = from
        fade.toValue = 0
        var animations: [CAAnimation] = [fade]
        if let (a, b) = scale {
            let s = CABasicAnimation(keyPath: "transform.scale")
            s.fromValue = a
            s.toValue = b
            animations.append(s)
        }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        CATransaction.setCompletionBlock { layer.removeFromSuperlayer() }
        layer.add(group, forKey: "fade")
        CATransaction.commit()
    }
}

import AppKit
import CoreGraphics
import Foundation

/// Touching the panel moves the mouse pointer onto it. This hides the pointer
/// while fingers are down, and once they have lifted puts it back where it was
/// on the other screen, so a touch does not take it away from the laptop.
final class PointerReturn {
    /// The touch screen; nil while it is unplugged.
    var display: CGDirectDisplayID?
    /// Put the pointer back where it was.
    var returnHome = true
    /// Hide the pointer from the touch until it is back (or shown again).
    var hideCursor = true
    /// Seconds after the last lift. Long enough for a double tap.
    var delay: TimeInterval = 0.6
    /// True while the pointer must stay: momentum, or the app switcher open.
    var busy: () -> Bool = { false }
    private var home: CGPoint?
    private var touching = false
    private var generation = 0

    private var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }
    private var onPanel: Bool { display.map { CGDisplayBounds($0).contains(pointer) } ?? false }

    /// Call with each frame, before the gesture engine moves the pointer.
    func frame(fingers: Int) {
        if fingers > 0 && !touching {
            touching = true
            generation += 1  // cancels a pending return
            if returnHome && home == nil && !onPanel { home = pointer }
            if hideCursor { Cursor.hide() }
        } else if fingers == 0 && touching {
            touching = false
            schedule()
        }
    }

    private func schedule(after: TimeInterval? = nil) {
        let g = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + (after ?? delay)) { [weak self] in
            guard let self, g == self.generation, !self.touching else { return }
            if self.busy() {
                self.schedule(after: 0.1)
                return
            }
            // Unless the mouse or trackpad took the pointer off the panel already.
            if let h = self.home, self.onPanel {
                CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: h, mouseButton: .left)?
                    .post(tap: .cghidEventTap)
            }
            self.home = nil
            Cursor.show()
        }
    }
}

/// Hides and shows the system pointer. A background app may only do that
/// with the window server's private "SetsCursorInBackground" connection
/// property; without it the calls do nothing.
enum Cursor {
    private static var hidden = false
    private static var allowed = false

    private static func allowInBackground() {
        guard !allowed else { return }
        allowed = true
        typealias ConnectionFn = @convention(c) () -> Int32
        typealias SetPropertyFn = @convention(c) (Int32, Int32, CFString, CFTypeRef) -> Int32
        let all = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        guard let c = dlsym(all, "_CGSDefaultConnection"), let s = dlsym(all, "CGSSetConnectionProperty") else {
            print("Cannot hide the pointer: the window server call is missing.")
            return
        }
        let conn = unsafeBitCast(c, to: ConnectionFn.self)()
        _ = unsafeBitCast(s, to: SetPropertyFn.self)(conn, conn, "SetsCursorInBackground" as CFString, kCFBooleanTrue)
    }

    static func hide() {
        guard !hidden else { return }
        allowInBackground()
        hidden = CGDisplayHideCursor(CGMainDisplayID()) == .success
    }

    /// Safe to call when not hidden.
    static func show() {
        guard hidden else { return }
        hidden = false
        CGDisplayShowCursor(CGMainDisplayID())
    }
}

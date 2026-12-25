import CoreGraphics
import Foundation

/// Prints what would be posted. Used by `run --dry-run` and the self-test.
final class LogSink: PointerSink {
    private(set) var log: [String] = []
    var echo = true

    private func add(_ s: String) {
        log.append(s)
        if echo { print(s) }
    }
    private func f(_ p: CGPoint) -> String { "(\(Int(p.x)),\(Int(p.y)))" }

    func move(to p: CGPoint) { add("move \(f(p))") }
    func leftDown(at p: CGPoint, clickCount: Int) { add("down \(f(p)) x\(clickCount)") }
    func leftDrag(to p: CGPoint) { add("drag \(f(p))") }
    func leftUp(at p: CGPoint, clickCount: Int) { add("up \(f(p)) x\(clickCount)") }
    func rightClick(at p: CGPoint) { add("right \(f(p))") }
    func scroll(dx: CGFloat, dy: CGFloat, at p: CGPoint, phase: ScrollPhase) { add("scroll \(Int(dx)),\(Int(dy))") }
    func scrollEnd(velocityX: CGFloat, velocityY: CGFloat, at p: CGPoint) {
        if hypot(velocityX, velocityY) >= minFlingSpeed { add("fling \(Int(velocityX.rounded())),\(Int(velocityY.rounded()))") }
    }
    var minFlingSpeed: CGFloat = 300
    /// Pretend a momentum scroll is running, for the self-test.
    var flinging = false
    func cancelMomentum() -> Bool {
        defer { flinging = false }
        return flinging
    }
    func gesture(_ name: String) -> Bool {
        add("gesture \(name)" + (describeAction.map { " -> " + $0(name) } ?? ""))
        guard isSwitcher?(name) ?? false else { return false }
        add("switcher " + (switcherStartsForward(name) ? "next" : "previous"))
        return true
    }
    func switcherStep(forward: Bool) { add("switcher " + (forward ? "next" : "previous")) }
    func switcherEnd() { add("switcher pick") }
    func pinch(_ phase: PinchPhase, magnification: CGFloat, at p: CGPoint) {
        switch phase {
        case .began: add("pinch begin \(f(p))")
        case .changed: add(String(format: "pinch %+.3f", magnification))
        case .ended: add("pinch end")
        }
    }
    func rotate(_ phase: PinchPhase, degrees: CGFloat, at p: CGPoint) {
        switch phase {
        case .began: add("rotate begin \(f(p))")
        case .changed: add(String(format: "rotate %+.1f", degrees))
        case .ended: add("rotate end")
        }
    }
    /// Set to report which gestures open the app switcher.
    var isSwitcher: ((String) -> Bool)?
    /// Set by `run --dry-run` to show the action each gesture would trigger.
    var describeAction: ((String) -> String)?
}

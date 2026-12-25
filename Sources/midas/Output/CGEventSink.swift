import CoreGraphics
import Foundation

/// Posts real pointer events. Needs the Accessibility permission.
final class CGEventSink: PointerSink {
    private let source = CGEventSource(stateID: .hidSystemState)
    /// Replaced when the config is reloaded.
    var actions: GestureActions

    init(actions: GestureActions) { self.actions = actions }

    func gesture(_ name: String) -> Bool {
        if case .appSwitcher? = actions.action(for: name) {
            AppSwitcher.shared.begin(forward: switcherStartsForward(name))
            return true
        }
        actions.perform(name)
        return false
    }
    func switcherStep(forward: Bool) { AppSwitcher.shared.step(forward: forward) }
    func switcherEnd() { AppSwitcher.shared.end() }

    func rotate(_ phase: PinchPhase, degrees: CGFloat, at p: CGPoint) {
        Magnify.postRotation(phase, degrees: degrees, at: p)
    }

    // MARK: Pinch

    /// Zoom made so far by a `keys` pinch that has not yet pressed a key.
    private var pinchScale: CGFloat = 1

    func pinch(_ phase: PinchPhase, magnification: CGFloat, at p: CGPoint) {
        switch actions.pinch {
        case .none:
            break
        case .magnify:
            Magnify.post(phase, magnification: magnification, at: p)
        case .keys:
            // cmd+= or cmd+- for each `pinchKeyStep` of zoom.
            if phase == .began { pinchScale = 1 }
            pinchScale *= max(1 + magnification, 0.1)
            let step = actions.pinchKeyStep
            while pinchScale >= step { GestureActions.zoomIn.post(); pinchScale /= step }
            while pinchScale <= 1 / step { GestureActions.zoomOut.post(); pinchScale *= step }
        }
    }

    private func mouse(_ type: CGEventType, _ p: CGPoint, button: CGMouseButton = .left, clicks: Int = 1) {
        guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: p, mouseButton: button) else { return }
        e.setIntegerValueField(.mouseEventClickState, value: Int64(clicks))
        e.post(tap: .cghidEventTap)
    }

    /// Called for every press sent, for touch feedback.
    var onPress: ((CGPoint) -> Void)?

    func move(to p: CGPoint) { mouse(.mouseMoved, p) }
    func leftDown(at p: CGPoint, clickCount: Int) {
        mouse(.leftMouseDown, p, clicks: clickCount)
        onPress?(p)
    }
    func leftDrag(to p: CGPoint) { mouse(.leftMouseDragged, p) }
    func leftUp(at p: CGPoint, clickCount: Int) { mouse(.leftMouseUp, p, clicks: clickCount) }

    func rightClick(at p: CGPoint) {
        mouse(.rightMouseDown, p, button: .right)
        mouse(.rightMouseUp, p, button: .right)
        onPress?(p)
    }

    // Scroll events carry the phases a trackpad sends, so apps treat them as a
    // gesture: scroll phase began/changed/ended while fingers are down, then
    // momentum phase begin/continue/end while coasting.
    private enum Phase {
        static let began: Int64 = 1, changed: Int64 = 2, ended: Int64 = 4
        static let momentumBegin: Int64 = 1, momentumContinue: Int64 = 2, momentumEnd: Int64 = 3
    }

    /// Fractions of a point not yet sent, so slow scrolls do not stall.
    private var remainder = CGVector(dx: 0, dy: 0)

    private func postScroll(dx: CGFloat, dy: CGFloat, at p: CGPoint, phase: Int64, momentum: Int64, always: Bool) {
        let fx = dx + remainder.dx, fy = dy + remainder.dy
        let ix = Int32(fx.rounded(.towardZero)), iy = Int32(fy.rounded(.towardZero))
        remainder = CGVector(dx: fx - CGFloat(ix), dy: fy - CGFloat(iy))
        guard always || ix != 0 || iy != 0,
              let e = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: iy, wheel2: ix, wheel3: 0)
        else { return }
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
        e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
        e.location = p
        e.post(tap: .cghidEventTap)
    }

    func scroll(dx: CGFloat, dy: CGFloat, at p: CGPoint, phase: ScrollPhase) {
        if phase == .began { remainder = CGVector(dx: 0, dy: 0) }
        postScroll(dx: dx, dy: dy, at: p, phase: phase == .began ? Phase.began : Phase.changed,
                   momentum: 0, always: phase == .began)
    }

    // Momentum: velocity decays by `deceleration` per millisecond (iOS's
    // normal rate), stepped at 120 Hz, until it drops below `stopSpeed`.
    private var timer: DispatchSourceTimer?
    private var velocity = CGVector(dx: 0, dy: 0)
    private var momentumAt = CGPoint.zero
    private var lastTick: TimeInterval = 0
    private var momentumStarted = false
    var deceleration: CGFloat = 0.996
    var minFlingSpeed: CGFloat = 300
    var maxFlingSpeed: CGFloat = 5000
    var stopSpeed: CGFloat = 15

    func scrollEnd(velocityX: CGFloat, velocityY: CGFloat, at p: CGPoint) {
        postScroll(dx: 0, dy: 0, at: p, phase: Phase.ended, momentum: 0, always: true)
        let speed = hypot(velocityX, velocityY)
        guard deceleration > 0, speed >= minFlingSpeed else { return }
        let k = min(1, maxFlingSpeed / speed)
        velocity = CGVector(dx: velocityX * k, dy: velocityY * k)
        momentumAt = p
        momentumStarted = false
        remainder = CGVector(dx: 0, dy: 0)
        lastTick = ProcessInfo.processInfo.systemUptime
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now(), repeating: 1.0 / 120)
        t.setEventHandler { [weak self] in self?.coast() }
        timer = t
        t.resume()
    }

    private func coast() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = CGFloat(now - lastTick)
        lastTick = now
        let decay = pow(deceleration, dt * 1000)
        velocity = CGVector(dx: velocity.dx * decay, dy: velocity.dy * decay)
        if hypot(velocity.dx, velocity.dy) < stopSpeed {
            cancelMomentum()
            return
        }
        postScroll(dx: velocity.dx * dt, dy: velocity.dy * dt, at: momentumAt, phase: 0,
                   momentum: momentumStarted ? Phase.momentumContinue : Phase.momentumBegin, always: !momentumStarted)
        momentumStarted = true
    }

    /// True while momentum is scrolling.
    var coasting: Bool { timer != nil }

    @discardableResult func cancelMomentum() -> Bool {
        guard let t = timer else { return false }
        t.cancel()
        timer = nil
        if momentumStarted {
            postScroll(dx: 0, dy: 0, at: momentumAt, phase: 0, momentum: Phase.momentumEnd, always: true)
        }
        momentumStarted = false
        return true
    }
}

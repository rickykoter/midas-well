import CoreGraphics
import Foundation

/// One finger on the panel, already mapped to global display coordinates.
struct Contact: Equatable {
    var id: Int
    var point: CGPoint
}

/// Where the gesture engine sends pointer actions. The real sink posts CGEvents;
/// the self-test uses a recording sink.
protocol PointerSink {
    func move(to p: CGPoint)
    func leftDown(at p: CGPoint, clickCount: Int)
    func leftDrag(to p: CGPoint)
    func leftUp(at p: CGPoint, clickCount: Int)
    func rightClick(at p: CGPoint)
    func scroll(dx: CGFloat, dy: CGFloat, at p: CGPoint, phase: ScrollPhase)
    /// The fingers lifted after scrolling; velocity in points per second.
    /// The sink coasts on from there (momentum), as the trackpad does.
    func scrollEnd(velocityX: CGFloat, velocityY: CGFloat, at p: CGPoint)
    /// Stops any momentum scroll. Returns true if one was running.
    @discardableResult func cancelMomentum() -> Bool
    /// A named gesture such as "three-swipe-left" or "edge-right"; what it
    /// does comes from the gesture config. Returns true if the action is the
    /// app switcher, which then follows the fingers until they lift.
    @discardableResult func gesture(_ name: String) -> Bool
    func switcherStep(forward: Bool)
    func switcherEnd()
    /// Two fingers spreading or closing: zoom. `magnification` is the change
    /// since the last call (0.02 = 2% larger), as a trackpad pinch reports it.
    func pinch(_ phase: PinchPhase, magnification: CGFloat, at p: CGPoint)
    /// Two fingers twisting: rotate. `degrees` is the change since the last
    /// call, counterclockwise positive, as a trackpad rotation reports it.
    func rotate(_ phase: PinchPhase, degrees: CGFloat, at p: CGPoint)
}

enum ScrollPhase { case began, changed }
enum PinchPhase { case began, changed, ended }

/// Turns frames of contacts into pointer actions and named gestures.
///
/// - 1 finger: tap, double tap, drag, press and hold.
/// - 1 finger from a screen edge, moving inward: "edge-left|right|top|bottom".
/// - 2 fingers: scroll; a quick tap is a right click; spreading or closing
///   them zooms (pinch).
/// - 3 or more: "three-swipe-<dir>", "three-tap", and the same for four and five.
///
/// A single finger does not press the button straight away. The press is held
/// back until the finger lifts (tap), moves past `slop` (drag) or stays for
/// `holdDelay` (press and hold). That gap is what lets more fingers turn the
/// touch into a scroll or a gesture without a stray click.
final class GestureEngine {
    var slop: CGFloat = 8
    /// Long enough that a second finger landing a moment after the first
    /// still makes a scroll, not a press and a text selection.
    var holdDelay: TimeInterval = 0.35
    /// A press that has moved less than `lateSecondFingerDistance` is let go
    /// and becomes a scroll if a second finger lands within this long of the
    /// first touch.
    var lateSecondFinger: TimeInterval = 0.6
    var lateSecondFingerDistance: CGFloat = 40
    /// One finger moving scrolls, as on an iPad; to drag, touch and hold
    /// for `holdDelay` first, then move. Off: one finger moving drags.
    var oneFingerScroll = false
    /// Set when a touch lands right after a tap at the same spot: if it
    /// moves, it drags at once (tap, then touch and drag).
    private var tapDrag = false
    /// Where the finger of a pending touch has been, for the fling speed if
    /// the touch turns into a scroll.
    private var pendingSamples: [(t: TimeInterval, p: CGPoint)] = []
    /// Some panels report a lifting finger again just after any lift. A
    /// one-finger touch this soon, near where a finger lifted, is ignored and
    /// leaves momentum running. It can also swallow the second tap of a fast
    /// double click, so it is off (0) unless a panel needs it; the MP161E6T does not.
    var liftEcho: TimeInterval = 0
    var doubleTapInterval: TimeInterval = 0.35
    var doubleTapDistance: CGFloat = 24
    var twoFingerTapMax: TimeInterval = 0.30
    /// Centroid travel that makes a multi-finger touch a swipe.
    var swipeDistance: CGFloat = 90
    var multiTapMax: TimeInterval = 0.35
    /// The panel's display, in global coordinates. Edge swipes need it.
    var bounds: CGRect?
    /// Width of the edge zones as a fraction of the display; 0 turns edge swipes off.
    var edgeMargin: CGFloat = 0.025
    /// Inward travel from an edge that fires the edge gesture.
    var edgeSwipeDistance: CGFloat = 60
    /// Multiplies scroll distances; negative reverses the direction.
    var scrollScale: CGFloat = 1
    /// A finger that moves further than this between two frames is a glitch
    /// (the MP161E6T sometimes reports a lifting finger back at its starting
    /// point), so that frame's movement is dropped and tracking restarts there.
    var maxStep: CGFloat = 120
    /// The step limit grows with the time between frames up to this speed
    /// (points per second), so a fast real flick is not taken for a glitch.
    var maxGlitchFreeSpeed: CGFloat = 6000
    var switcherStep: CGFloat = 100
    /// Two fingers whose spacing changes by this much, and by more than their
    /// midpoint has moved, pinch (zoom) instead of scrolling. A pinch can
    /// only start before the scroll does. 0 turns pinching off.
    var pinchDistance: CGFloat = 18
    /// The same for twisting: how far the fingers move around each other,
    /// in points, before it rotates. 0 turns rotating off.
    var rotateDistance: CGFloat = 0
    /// A finger held still this long is a right click, as a long press on
    /// an iPad. Holding it for `holdDelay` and then moving still drags.
    /// 0: holding presses the button at `holdDelay` (press and hold).
    var longPressRightClick: TimeInterval = 0
    /// A held finger drifts: once the hold has started, it must move this
    /// far (not `slop`) to become a drag instead of a long press.
    var longPressSlop: CGFloat = 12

    enum Edge: String { case left, right, top, bottom }

    private enum State {
        case idle
        case pending(id: Int, start: CGPoint, last: CGPoint, since: TimeInterval, edge: Edge?)
        case dragging(id: Int, last: CGPoint, clicks: Int)
        case scrolling(last: CGPoint, start: CGPoint, since: TimeInterval, moved: Bool)
        case multi(fingers: Int, start: CGPoint, since: TimeInterval, fired: Bool, moved: Bool)
        /// App switcher open; each `switcherStep` of sideways travel from
        /// `anchor` moves the selection.
        case switching(fingers: Int, anchor: CGFloat)
        /// Two fingers zooming; `spacing` is their (smoothed) distance apart
        /// when the last zoom step was sent.
        case pinching(ids: Set<Int>, spacing: CGFloat, at: CGPoint)
        /// Two fingers rotating; `angle` (radians) of the line between them
        /// when the last rotation step was sent.
        case rotating(ids: Set<Int>, angle: CGFloat, at: CGPoint)
        case ignoring  // wait until every finger has lifted
        /// A finger reported again just after a lift: ignored while alone.
        case echo
    }

    private var state: State = .idle
    private var lastTap: (at: CGPoint, time: TimeInterval)?
    private var lastCentroid: CGPoint?
    /// A finger left a multi-finger touch; its return must not count as travel.
    private var multiDropout = false
    private var previous: [Int: CGPoint] = [:]
    private var previousTime: TimeInterval?
    /// Where the button went down, while the drag is still short and young
    /// enough that a late second finger turns it into a scroll.
    private var holdPress: CGPoint?
    /// Scroll position = centroid of the fingers down + this offset. When a
    /// finger drops out or comes back the offset absorbs the centroid jump,
    /// so the scroll goes on with the fingers still down, without a jump.
    private var scrollOffset = CGVector(dx: 0, dy: 0)
    private var scrollIDs: Set<Int> = []
    private var scrollRaw: CGPoint?
    /// Spacing of the two fingers when they landed, while a pinch can still
    /// start, and which fingers they were.
    private var pinchBase: CGFloat?
    private var pinchIDs: Set<Int> = []
    private var pinchSpacing: CGFloat?
    /// Angle of the line between the two fingers when they landed, and its
    /// smoothed value while rotating.
    private var rotateBase: CGFloat?
    private var rotateAngle: CGFloat?
    /// When the fingers last all lifted, and where they were.
    private var lastLift: (t: TimeInterval, points: [CGPoint])?
    /// An echo lands within this distance of where a finger lifted.
    var liftEchoDistance: CGFloat = 30
    /// Recent two-finger centroids, for the release velocity.
    private var scrollSamples: [(t: TimeInterval, p: CGPoint)] = []
    private var scrollStarted = false
    /// Set when a touch stopped a momentum scroll; that touch must not click.
    private var swallowTap = false
    /// How far back the release velocity looks.
    var velocityWindow: TimeInterval = 0.1
    /// Fingers of one hand land up to about this far apart. Until it has
    /// passed since the first touch, movement starts no drag or scroll, so a
    /// late finger can still turn one finger into two or two into three.
    var landingWindow: TimeInterval = 0.12
    private var touchStart: TimeInterval = 0
    private func landing(_ now: TimeInterval) -> Bool { now - touchStart < landingWindow }
    /// Weight of each new two-finger centroid (1 = no smoothing). Lower
    /// values steady small finger jitter at the cost of a little lag.
    var scrollSmoothing: CGFloat = 1
    private var smoothed: CGPoint?
    /// Fling speed: a least-squares line through the raw positions of this
    /// last stretch before the lift. 0 uses the older average over
    /// `velocityWindow` of smoothed positions.
    var flingFitWindow: TimeInterval = 0
    /// Scroll what the smoothing had not caught up with before the lift.
    var flushOnLift = false
    private let sink: PointerSink

    init(sink: PointerSink) { self.sink = sink }

    /// True while a finger is down but the press has not been sent yet. The
    /// caller should call `tick` once `holdDelay` has passed.
    var needsTick: Bool {
        if case .pending = state { return true }
        return false
    }

    func tick(now: TimeInterval) {
        guard case let .pending(id, start, last, since, edge) = state, now - since >= holdDelay else { return }
        // A finger travelling inward from an edge is a gesture in progress.
        if edge != nil && distance(last, start) > slop { return }
        if longPressRightClick > 0 && !tapDrag {
            // Held still: no press yet. Moving from here drags; holding on
            // is a right click.
            guard now - since >= longPressRightClick else { return }
            sink.rightClick(at: start)
            lastTap = nil
            state = .ignoring
            return
        }
        let clicks = clickCount(at: start, now: now)
        sink.leftDown(at: start, clickCount: clicks)
        if last != start { sink.leftDrag(to: last) }
        holdPress = start
        state = .dragging(id: id, last: last, clicks: clicks)
    }

    /// Drops the touch in progress without finishing it the way a lift
    /// would: no click, no fling. Lets go of anything held down.
    func cancel() {
        switch state {
        case let .dragging(_, last, clicks):
            sink.leftUp(at: last, clickCount: clicks)
        case let .scrolling(_, start, _, _):
            if scrollStarted { sink.scrollEnd(velocityX: 0, velocityY: 0, at: start) }
        case let .pinching(_, _, at):
            sink.pinch(.ended, magnification: 0, at: at)
        case let .rotating(_, _, at):
            sink.rotate(.ended, degrees: 0, at: at)
        case .switching:
            sink.switcherEnd()
        default:
            break
        }
        scrollStarted = false
        holdPress = nil
        tapDrag = false
        previous = [:]
        previousTime = nil
        lastCentroid = nil
        state = .idle
    }

    func update(_ contacts: [Contact], now: TimeInterval) {
        let dt = previousTime.map { min(max(now - $0, 0), 0.025) } ?? 0
        let stepLimit = max(maxStep, maxGlitchFreeSpeed * CGFloat(dt))
        previousTime = contacts.isEmpty ? nil : now
        let glitch = contacts.contains { c in previous[c.id].map { distance($0, c.point) > stepLimit } ?? false }
        let before = previous
        previous = Dictionary(contacts.map { ($0.id, $0.point) }, uniquingKeysWith: { a, _ in a })
        if contacts.isEmpty && !before.isEmpty { lastLift = (now, Array(before.values)) }
        switch state {
        case .idle:
            if !contacts.isEmpty {
                if contacts.count == 1, let lift = lastLift, now - lift.t < liftEcho,
                   lift.points.contains(where: { distance($0, contacts[0].point) <= liftEchoDistance }) {
                    // The panel reported a lifted finger again: ignore it,
                    // and leave any momentum running.
                    state = .echo
                    return
                }
                swallowTap = sink.cancelMomentum()
                touchStart = now
                holdPress = nil
            }
            if contacts.count == 1 {
                let p = contacts[0].point
                sink.move(to: p)
                tapDrag = clickCount(at: p, now: now) == 2
                pendingSamples = [(now, p)]
                state = .pending(id: contacts[0].id, start: p, last: p, since: now, edge: tapDrag ? nil : edge(at: p))
            } else if contacts.count == 2 {
                beginScroll(contacts, now: now)
            } else if contacts.count >= 3 {
                beginMulti(contacts, now: now)
            }

        case let .pending(id, start, _, since, edge):
            if contacts.count >= 3 {
                beginMulti(contacts, now: since, start: carried(start, contacts, before))
            } else if contacts.count == 2 {
                beginScroll(contacts, now: since)
            } else if glitch, contacts.count == 1 {
                // One glitch frame: no drag, and keep the last good point.
                break
            } else if contacts.count == 1, contacts[0].id != id {
                // The panel lost the finger and now sees another one: start
                // over from the new finger instead of reading the gap as
                // movement.
                let p = contacts[0].point
                sink.move(to: p)
                pendingSamples = [(now, p)]
                state = .pending(id: contacts[0].id, start: p, last: p, since: since, edge: self.edge(at: p))
            } else if let c = contacts.first(where: { $0.id == id }) ?? contacts.first {
                let p = c.point
                pendingSamples.append((now, p))
                if let edge, let inward = inwardTravel(from: start, to: p, edge: edge) {
                    if inward >= edgeSwipeDistance {
                        if sink.gesture("edge-\(edge.rawValue)") {
                            lastCentroid = p
                            state = .switching(fingers: 1, anchor: p.x)
                        } else {
                            state = .ignoring
                        }
                    } else {
                        state = .pending(id: c.id, start: start, last: p, since: since, edge: edge)
                    }
                } else if distance(p, start) > slop
                            && !(longPressRightClick > 0 && !tapDrag && now - since >= holdDelay && distance(p, start) <= longPressSlop) {
                    if tapDrag {
                        // Tap, then touch and move: drag straight away.
                        tapDrag = false
                        lastTap = nil
                        sink.leftDown(at: start, clickCount: 1)
                        sink.leftDrag(to: p)
                        state = .dragging(id: c.id, last: p, clicks: 1)
                    } else if longPressRightClick > 0 && now - since >= holdDelay {
                        // Held, then moved: a drag from where it was held.
                        let clicks = clickCount(at: start, now: now)
                        sink.leftDown(at: start, clickCount: clicks)
                        sink.leftDrag(to: p)
                        holdPress = start
                        state = .dragging(id: c.id, last: p, clicks: clicks)
                    } else if oneFingerScroll {
                        // Moved before the hold delay: a scroll, not a drag.
                        // It starts at once: a second finger would scroll
                        // too, and a third can still make a gesture.
                        beginScroll([c], now: since, from: start)
                    } else if landing(now) {
                        // More fingers may still land; hold the drag back.
                        state = .pending(id: c.id, start: start, last: p, since: since, edge: nil)
                    } else {
                        let clicks = clickCount(at: start, now: now)
                        sink.leftDown(at: start, clickCount: clicks)
                        sink.leftDrag(to: p)
                        holdPress = start
                        state = .dragging(id: c.id, last: p, clicks: clicks)
                    }
                } else {
                    state = .pending(id: c.id, start: start, last: p, since: since, edge: edge)
                    tick(now: now)
                }
            } else {
                // Lifted before the press was sent. A tap, unless the finger
                // had started an edge swipe and then given up, or the touch
                // only stopped a momentum scroll.
                if swallowTap {
                    swallowTap = false
                    state = .idle
                    return
                }
                if case let .pending(_, _, last, _, edge) = state, distance(last, start) > slop {
                    if edge == nil {
                        // A quick drag that ended inside the landing window.
                        let clicks = clickCount(at: start, now: now)
                        sink.leftDown(at: start, clickCount: clicks)
                        sink.leftDrag(to: last)
                        sink.leftUp(at: last, clickCount: clicks)
                        lastTap = nil  // a drag, not a tap
                    }
                    state = .idle
                    return
                }
                let clicks = clickCount(at: start, now: now)
                sink.leftDown(at: start, clickCount: clicks)
                sink.leftUp(at: start, clickCount: clicks)
                lastTap = (start, now)
                state = .idle
            }

        case let .dragging(id, last, clicks):
            if let press = holdPress, contacts.count == 2, now - touchStart <= lateSecondFinger,
               distance(last, press) <= lateSecondFingerDistance {
                // A press that is young and short, and a second finger
                // followed: let go and scroll instead of selecting text.
                sink.leftUp(at: last, clickCount: clicks)
                holdPress = nil
                lastTap = nil
                beginScroll(contacts, now: now)
                return
            }
            // Extra fingers are ignored once a drag has started.
            if let c = contacts.first(where: { $0.id == id }) {
                if let press = holdPress, distance(c.point, press) > lateSecondFingerDistance { holdPress = nil }
                // A glitch frame (often the lifting finger reported back at
                // its start) must not move the drag.
                if c.point != last && !glitch {
                    sink.leftDrag(to: c.point)
                    state = .dragging(id: id, last: c.point, clicks: clicks)
                }
            } else {
                sink.leftUp(at: last, clickCount: clicks)
                holdPress = nil
                // A drag is not a tap: the next touch nearby must not become
                // a double click.
                lastTap = nil
                state = contacts.isEmpty ? .idle : .ignoring
            }

        case let .scrolling(last, start, since, moved):
            if contacts.isEmpty {
                if !moved && now - since <= twoFingerTapMax && !swallowTap { sink.rightClick(at: start) }
                if moved && !scrollStarted, let c = smoothed, c != last {
                    // A flick that ended inside the landing window: send the
                    // scroll that was held back.
                    sink.scroll(dx: (c.x - last.x) * scrollScale, dy: (c.y - last.y) * scrollScale, at: start, phase: .began)
                    scrollStarted = true
                }
                if scrollStarted && flushOnLift, let raw = scrollRaw, raw != last {
                    sink.scroll(dx: (raw.x - last.x) * scrollScale, dy: (raw.y - last.y) * scrollScale, at: start, phase: .changed)
                }
                if scrollStarted {
                    let v = releaseVelocity(now: now)
                    sink.scrollEnd(velocityX: v.dx * scrollScale, velocityY: v.dy * scrollScale, at: start)
                }
                scrollStarted = false
                state = .idle
            } else if contacts.count >= 3 && (!moved || landing(now)) {
                // End the scroll the apps have seen begin, without momentum.
                if scrollStarted {
                    sink.scrollEnd(velocityX: 0, velocityY: 0, at: start)
                    scrollStarted = false
                }
                // `start` is in scroll coordinates (centroid plus scrollOffset).
                beginMulti(contacts, now: since, start: carried(start, contacts, before, offset: scrollOffset))
            } else if contacts.count <= 2 {
                // One or two fingers. When a finger drops out or comes back,
                // the centroid jumps; the offset takes that jump out, and the
                // fingers still down keep the scroll (and its velocity) going.
                let ids = Set(contacts.map(\.id))
                let centre = centroid(contacts)
                if ids != scrollIDs, let prevRaw = scrollRaw {
                    let moves = contacts.compactMap { c in
                        scrollIDs.contains(c.id) ? before[c.id].map { (c.point.x - $0.x, c.point.y - $0.y) } : nil
                    }
                    let n = CGFloat(max(moves.count, 1))
                    let carried = CGPoint(x: prevRaw.x + moves.map(\.0).reduce(0, +) / n,
                                          y: prevRaw.y + moves.map(\.1).reduce(0, +) / n)
                    scrollOffset = CGVector(dx: carried.x - centre.x, dy: carried.y - centre.y)
                    scrollIDs = ids
                }
                let raw = CGPoint(x: centre.x + scrollOffset.dx, y: centre.y + scrollOffset.dy)
                scrollRaw = raw
                // Before the scroll starts, two fingers that spread or close
                // more than they travel are a pinch. While it is unclear,
                // the scroll waits.
                var maybePinch = false
                if let base = pinchBase, contacts.count == 2, !scrollStarted, !glitch {
                    let d = fingerSpacing(contacts)
                    if ids != pinchIDs {
                        pinchBase = d  // a finger came back: measure afresh
                        rotateBase = fingerAngle(contacts)
                        pinchIDs = ids
                    } else {
                        let spread = abs(d - base), travel = distance(raw, start)
                        // How far the fingers have moved around each other.
                        let a = fingerAngle(contacts)
                        let twist = rotateBase.map { abs(angleDelta(a, $0)) * d } ?? 0
                        if rotateDistance > 0 && twist >= rotateDistance && twist > travel * 1.2 && twist > spread,
                           let base = rotateBase {
                            scrollSamples.removeAll()
                            pinchBase = nil
                            rotateAngle = a
                            sink.rotate(.began, degrees: 0, at: start)
                            sink.rotate(.changed, degrees: -angleDelta(a, base) * 180 / .pi, at: start)
                            state = .rotating(ids: ids, angle: a, at: start)
                            return
                        }
                        if pinchDistance > 0 && spread >= pinchDistance && spread > travel * 1.2 && spread >= twist {
                            scrollSamples.removeAll()
                            pinchBase = nil
                            pinchSpacing = d
                            sink.pinch(.began, magnification: 0, at: start)
                            sink.pinch(.changed, magnification: d / base - 1, at: start)
                            state = .pinching(ids: ids, spacing: d, at: start)
                            return
                        }
                        let change = max(pinchDistance > 0 ? spread : 0, rotateDistance > 0 ? twist : 0)
                        maybePinch = change > 3 && change >= travel * 0.8
                    }
                }
                let c: CGPoint
                if let s = smoothed, !glitch {
                    c = CGPoint(x: s.x + (raw.x - s.x) * scrollSmoothing, y: s.y + (raw.y - s.y) * scrollSmoothing)
                } else {
                    c = raw
                }
                smoothed = c
                let nowMoved = moved || distance(c, start) > slop
                if glitch {
                    scrollSamples.removeAll()
                } else if nowMoved && (landing(now) || maybePinch) && !scrollStarted {
                    // A third finger may still land: track, but do not scroll yet.
                    scrollSamples.append((now, flingFitWindow > 0 ? raw : c))
                    state = .scrolling(last: last, start: start, since: since, moved: true)
                    return
                } else if nowMoved {
                    if c != last {
                        // Content follows the fingers, as on a touch screen.
                        sink.scroll(dx: (c.x - last.x) * scrollScale, dy: (c.y - last.y) * scrollScale, at: start,
                                    phase: scrollStarted ? .changed : .began)
                        scrollStarted = true
                        // Still frames add no sample: fingers that rest
                        // before lifting are caught by the sample age.
                        scrollSamples.append((now, flingFitWindow > 0 ? raw : c))
                    }
                    scrollSamples.removeAll { now - $0.t > velocityWindow }
                }
                state = .scrolling(last: nowMoved ? c : last, start: start, since: since, moved: nowMoved)
            }

        case .multi(let fingers, var start, let since, let fired, var moved):
            if multiDropout, !glitch, let lc = lastCentroid {
                // While a finger is out, move the saved full-hand centroid by
                // how far the fingers still down travelled, so real travel
                // counts and only the jump from the finger leaving or
                // returning is taken out of the swipe.
                let moves = contacts.compactMap { c in before[c.id].map { (c.point.x - $0.x, c.point.y - $0.y) } }
                if !moves.isEmpty {
                    let n = CGFloat(moves.count)
                    lastCentroid = CGPoint(x: lc.x + moves.map(\.0).reduce(0, +) / n,
                                           y: lc.y + moves.map(\.1).reduce(0, +) / n)
                }
            }
            if contacts.count == fingers, let prev = lastCentroid, glitch || multiDropout {
                // A glitch, or a finger that dropped out and came back: move
                // the start by the centroid shift so it cannot fire a swipe.
                // Then fall through, so travel on this frame is checked now.
                let c = centroid(contacts)
                start = CGPoint(x: start.x + c.x - prev.x, y: start.y + c.y - prev.y)
                multiDropout = false
            }
            if contacts.count == fingers {
                lastCentroid = centroid(contacts)
            } else if !contacts.isEmpty && contacts.count < fingers {
                multiDropout = true  // keep lastCentroid from the full hand
                // Travel made while a finger is out still marks the touch as
                // moved, so lifting afterwards is not a tap.
                if let lc = lastCentroid, hypot(lc.x - start.x, lc.y - start.y) > slop * 2 {
                    moved = true
                    state = .multi(fingers: fingers, start: start, since: since, fired: fired, moved: true)
                }
            }
            if contacts.isEmpty {
                if !fired, let lc = lastCentroid, let dir = swipeDirection(dx: lc.x - start.x, dy: lc.y - start.y) {
                    // A quick swipe whose fingers lifted before it was
                    // reported as far enough: fire it now.
                    if sink.gesture("\(word(fingers))-swipe-\(dir)") { sink.switcherEnd() }
                } else if !fired && !moved && now - since <= multiTapMax {
                    sink.gesture("\(word(fingers))-tap")
                }
                lastCentroid = nil
                state = .idle
            } else if contacts.count > fingers {
                // Another finger landed; the centroid jumps. Keep the travel
                // the fingers already down have made, and measure from there.
                let all = centroid(contacts)
                lastCentroid = all
                multiDropout = false
                state = .multi(fingers: contacts.count, start: carried(start, contacts, before), since: since, fired: fired, moved: moved)
            } else if contacts.count == fingers && !fired {
                let c = centroid(contacts)
                let dx = c.x - start.x, dy = c.y - start.y
                let nowMoved = moved || hypot(dx, dy) > slop * 2
                if let dir = swipeDirection(dx: dx, dy: dy) {
                    if sink.gesture("\(word(fingers))-swipe-\(dir)") {
                        lastCentroid = c
                        state = .switching(fingers: fingers, anchor: c.x)
                    } else {
                        state = .multi(fingers: fingers, start: start, since: since, fired: true, moved: true)
                    }
                } else {
                    state = .multi(fingers: fingers, start: start, since: since, fired: fired, moved: nowMoved)
                }
            }
            // Fewer fingers than at the start: the hand is lifting; wait.

        case let .switching(fingers, anchor):
            if contacts.isEmpty {
                sink.switcherEnd()
                lastCentroid = nil
                state = .idle
            } else if contacts.count == fingers {
                let c = centroid(contacts)
                if lastCentroid == nil || glitch {
                    // First frame back at full count, or a glitch: carry the
                    // anchor along instead of counting the jump as travel.
                    let shift = lastCentroid.map { c.x - $0.x } ?? 0
                    lastCentroid = c
                    state = .switching(fingers: fingers, anchor: glitch ? anchor + shift : c.x)
                    return
                }
                lastCentroid = c
                var a = anchor
                while abs(c.x - a) >= switcherStep {
                    let forward = c.x > a
                    sink.switcherStep(forward: forward)
                    a += forward ? switcherStep : -switcherStep
                }
                state = .switching(fingers: fingers, anchor: a)
            } else {
                lastCentroid = nil  // fingers lifting or landing; wait
            }

        case let .pinching(ids, spacing, at):
            if contacts.isEmpty {
                sink.pinch(.ended, magnification: 0, at: at)
                state = .idle
            } else if contacts.count == 2 && !glitch && fingerSpacing(contacts) >= 1 {
                // (Two reports at one point give no spacing to zoom by.)
                let cur = Set(contacts.map(\.id))
                let raw = fingerSpacing(contacts)
                if cur != ids {
                    // A finger dropped out and came back: go on from here.
                    pinchSpacing = raw
                    state = .pinching(ids: cur, spacing: raw, at: at)
                    return
                }
                let d = (pinchSpacing ?? raw) + (raw - (pinchSpacing ?? raw)) * scrollSmoothing
                pinchSpacing = d
                // Sub-point jitter is not a zoom.
                if abs(d - spacing) >= 1 {
                    sink.pinch(.changed, magnification: d / spacing - 1, at: at)
                    state = .pinching(ids: ids, spacing: d, at: at)
                }
            }
            // One finger (a dropout, or the hand lifting) or more than two: wait.

        case let .rotating(ids, angle, at):
            if contacts.isEmpty {
                sink.rotate(.ended, degrees: 0, at: at)
                state = .idle
            } else if contacts.count == 2 && !glitch && fingerSpacing(contacts) >= 1 {
                let cur = Set(contacts.map(\.id))
                let raw = fingerAngle(contacts)
                if cur != ids {
                    // A finger dropped out and came back: go on from here.
                    rotateAngle = raw
                    state = .rotating(ids: cur, angle: raw, at: at)
                    return
                }
                let prev = rotateAngle ?? raw
                let a = prev + angleDelta(raw, prev) * scrollSmoothing
                rotateAngle = a
                let step = angleDelta(a, angle) * 180 / .pi
                // Jitter of a fraction of a degree is not a turn.
                if abs(step) >= 0.5 {
                    // Screen y points down, so a growing angle turns clockwise.
                    sink.rotate(.changed, degrees: -step, at: at)
                    state = .rotating(ids: ids, angle: a, at: at)
                }
            }

        case .ignoring:
            if contacts.isEmpty { state = .idle }

        case .echo:
            if contacts.isEmpty {
                state = .idle
            } else if contacts.count >= 2 {
                // Not an echo after all: more fingers make a real gesture.
                lastLift = nil
                state = .idle
                update(contacts, now: now)
            }
        }
    }

    private func releaseVelocity(now: TimeInterval) -> CGVector {
        defer { scrollSamples.removeAll() }
        let none = CGVector(dx: 0, dy: 0)
        // Fingers that rested before lifting have no velocity, and a few
        // milliseconds of movement is too noisy to fling on.
        guard scrollSamples.count >= 3, let first = scrollSamples.first, let last = scrollSamples.last,
              now - last.t <= velocityWindow, last.t - first.t >= 0.03 else { return none }
        var v: CGVector
        if flingFitWindow > 0 {
            var pts = scrollSamples.filter { last.t - $0.t <= flingFitWindow }
            // A slow frame can leave too few samples in the window: then fit
            // the last three, as long as they are recent enough.
            if pts.count < 3 { pts = Array(scrollSamples.suffix(3)) }
            guard pts.count >= 3, let fit = leastSquaresVelocity(pts) else { return none }
            v = fit
        } else {
            let dt = CGFloat(last.t - first.t)
            v = CGVector(dx: (last.p.x - first.p.x) / dt, dy: (last.p.y - first.p.y) / dt)
        }
        // Fingers that turned around just before lifting: no fling either way.
        let prev = scrollSamples[scrollSamples.count - 2].p
        let step = CGVector(dx: last.p.x - prev.x, dy: last.p.y - prev.y)
        if v.dx * step.dx + v.dy * step.dy < 0 { return none }  // a still last frame is no turnaround
        return v
    }

    private func leastSquaresVelocity(_ pts: [(t: TimeInterval, p: CGPoint)]) -> CGVector? {
        let n = CGFloat(pts.count)
        let mt = pts.map { CGFloat($0.t) }.reduce(0, +) / n
        let vt = pts.map { (CGFloat($0.t) - mt) * (CGFloat($0.t) - mt) }.reduce(0, +)
        guard vt > 0 else { return nil }
        let mx = pts.map(\.p.x).reduce(0, +) / n, my = pts.map(\.p.y).reduce(0, +) / n
        return CGVector(dx: pts.map { (CGFloat($0.t) - mt) * ($0.p.x - mx) }.reduce(0, +) / vt,
                        dy: pts.map { (CGFloat($0.t) - mt) * ($0.p.y - my) }.reduce(0, +) / vt)
    }

    /// `from` is where a one-finger scroll started: it has already moved, so
    /// it scrolls from there, and its lift is no right click.
    private func beginScroll(_ contacts: [Contact], now: TimeInterval, from: CGPoint? = nil) {
        scrollSamples.removeAll()
        smoothed = nil
        scrollStarted = false
        let c = centroid(contacts)
        scrollOffset = CGVector(dx: 0, dy: 0)
        scrollIDs = Set(contacts.map(\.id))
        pinchIDs = scrollIDs
        let twoFinger = from == nil && contacts.count == 2 && (pinchDistance > 0 || rotateDistance > 0)
        pinchBase = twoFinger ? fingerSpacing(contacts) : nil
        pinchSpacing = pinchBase
        rotateBase = twoFinger ? fingerAngle(contacts) : nil
        if let from {
            // Scroll the travel since the finger landed right away, then
            // follow the finger from here.
            scrollRaw = c
            smoothed = c
            sink.scroll(dx: (c.x - from.x) * scrollScale, dy: (c.y - from.y) * scrollScale, at: from, phase: .began)
            scrollStarted = true
            // The finger's path so far, so even a short flick has a speed.
            scrollSamples = pendingSamples.isEmpty ? [(now, from)] : pendingSamples
            state = .scrolling(last: c, start: from, since: now, moved: true)
        } else {
            scrollRaw = c
            sink.move(to: c)
            state = .scrolling(last: c, start: c, since: now, moved: false)
        }
    }

    private func swipeDirection(dx: CGFloat, dy: CGFloat) -> String? {
        guard max(abs(dx), abs(dy)) >= swipeDistance else { return nil }
        return abs(dx) >= abs(dy) ? (dx > 0 ? "right" : "left") : (dy > 0 ? "down" : "up")
    }

    /// Where a multi-finger touch should be measured from when fingers join:
    /// the new centroid, less the travel the fingers already down have made
    /// since `start`, so a finger landing mid-swipe does not reset it.
    /// `offset` turns the old fingers' centroid into `start`'s coordinates
    /// (a scroll measures from its centroid plus `scrollOffset`).
    private func carried(_ start: CGPoint, _ contacts: [Contact], _ before: [Int: CGPoint],
                         offset: CGVector = CGVector(dx: 0, dy: 0)) -> CGPoint {
        let all = centroid(contacts)
        let old = contacts.filter { before[$0.id] != nil }
        guard !old.isEmpty else { return all }
        let o = centroid(old)
        let c = CGPoint(x: o.x + offset.dx, y: o.y + offset.dy)
        return CGPoint(x: all.x - (c.x - start.x), y: all.y - (c.y - start.y))
    }

    private func beginMulti(_ contacts: [Contact], now: TimeInterval, start: CGPoint? = nil) {
        multiDropout = false
        lastCentroid = centroid(contacts)
        state = .multi(fingers: contacts.count, start: start ?? centroid(contacts), since: now, fired: false, moved: false)
    }

    private func word(_ n: Int) -> String {
        switch n {
        case 3: return "three"
        case 4: return "four"
        default: return "five"
        }
    }

    private func edge(at p: CGPoint) -> Edge? {
        guard let b = bounds, edgeMargin > 0 else { return nil }
        let mx = b.width * edgeMargin, my = b.height * edgeMargin
        if p.x - b.minX < mx { return .left }
        if b.maxX - p.x < mx { return .right }
        if p.y - b.minY < my { return .top }
        if b.maxY - p.y < my { return .bottom }
        return nil
    }

    /// Distance moved away from `edge`, or nil once the finger has moved more
    /// along the edge than away from it (then it is an ordinary drag).
    private func inwardTravel(from a: CGPoint, to b: CGPoint, edge: Edge) -> CGFloat? {
        let (inward, along): (CGFloat, CGFloat)
        switch edge {
        case .left: (inward, along) = (b.x - a.x, b.y - a.y)
        case .right: (inward, along) = (a.x - b.x, b.y - a.y)
        case .top: (inward, along) = (b.y - a.y, b.x - a.x)
        case .bottom: (inward, along) = (a.y - b.y, b.x - a.x)
        }
        if hypot(inward, along) <= slop { return 0 }
        return inward > abs(along) ? inward : nil
    }

    private func clickCount(at p: CGPoint, now: TimeInterval) -> Int {
        if let t = lastTap, now - t.time <= doubleTapInterval, distance(t.at, p) <= doubleTapDistance {
            return 2
        }
        return 1
    }

    private func centroid(_ cs: [Contact]) -> CGPoint {
        let n = CGFloat(cs.count)
        return CGPoint(x: cs.map(\.point.x).reduce(0, +) / n, y: cs.map(\.point.y).reduce(0, +) / n)
    }

    /// Angle of the line from the lower-numbered finger to the other, so it
    /// does not flip by half a turn when the panel lists them the other way.
    private func fingerAngle(_ cs: [Contact]) -> CGFloat {
        guard cs.count == 2 else { return 0 }
        let (a, b) = cs[0].id <= cs[1].id ? (cs[0].point, cs[1].point) : (cs[1].point, cs[0].point)
        return atan2(b.y - a.y, b.x - a.x)
    }

    /// a - b, wrapped into -pi...pi.
    private func angleDelta(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        remainder(a - b, 2 * .pi)
    }

    private func fingerSpacing(_ cs: [Contact]) -> CGFloat {
        cs.count == 2 ? distance(cs[0].point, cs[1].point) : 0
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }
}

/// A swipe to the left (or in from the right edge) starts by stepping back,
/// as cmd+shift+tab does; anything else steps forward.
func switcherStartsForward(_ name: String) -> Bool {
    !(name.hasSuffix("swipe-left") || name == "edge-right")
}

import CoreGraphics
import Foundation

// MARK: - Replay

enum BenchEvent {
    case down(Int), drag(CGPoint), up, right, scroll(CGVector), fling(CGFloat), gesture(String)
    /// One zoom step: the log of the scale it makes.
    case pinch(CGFloat)
    /// One rotation step, degrees.
    case rotate(CGFloat)
}

/// Records what the engine does, with the time of each event.
final class BenchSink: PointerSink {
    var now = 0.0
    var events: [(t: Double, e: BenchEvent)] = []
    var minFlingSpeed: CGFloat = 300
    var deceleration: CGFloat = 0.996
    private var momentumUntil = 0.0

    func move(to p: CGPoint) {}
    func leftDown(at p: CGPoint, clickCount: Int) { events.append((now, .down(clickCount))) }
    func leftDrag(to p: CGPoint) { events.append((now, .drag(p))) }
    func leftUp(at p: CGPoint, clickCount: Int) { events.append((now, .up)) }
    func rightClick(at p: CGPoint) { events.append((now, .right)) }
    func scroll(dx: CGFloat, dy: CGFloat, at p: CGPoint, phase: ScrollPhase) { events.append((now, .scroll(CGVector(dx: dx, dy: dy)))) }
    func scrollEnd(velocityX: CGFloat, velocityY: CGFloat, at p: CGPoint) {
        let v = hypot(velocityX, velocityY)
        guard v >= minFlingSpeed else { return }
        events.append((now, .fling(v)))
        // As long as CGEventSink would coast, down to its stop speed of 15.
        momentumUntil = now + log(15 / Double(v)) / log(Double(deceleration)) / 1000
    }
    func cancelMomentum() -> Bool {
        defer { momentumUntil = 0 }
        return now < momentumUntil
    }
    func gesture(_ name: String) -> Bool { events.append((now, .gesture(name))); return false }
    func switcherStep(forward: Bool) {}
    func switcherEnd() {}
    func pinch(_ phase: PinchPhase, magnification: CGFloat, at p: CGPoint) {
        if phase == .changed { events.append((now, .pinch(log(1 + magnification)))) }
    }
    func rotate(_ phase: PinchPhase, degrees: CGFloat, at p: CGPoint) {
        if phase == .changed { events.append((now, .rotate(degrees))) }
    }
}

/// Runs a trace through a fresh engine, ticking it every 30 ms while it
/// waits on one, as `run` does.
func replay(_ trace: Trace, settings: EngineSettings, minFlingSpeed: CGFloat = 300) -> [(t: Double, e: BenchEvent)] {
    let sink = BenchSink()
    sink.minFlingSpeed = minFlingSpeed
    let engine = GestureEngine(sink: sink)
    settings.apply(to: engine)
    engine.bounds = CGRect(origin: .zero, size: trace.size)
    var nextTick: Double?
    func tick(until t: Double) {
        while let nt = nextTick, nt <= t {
            sink.now = nt
            engine.tick(now: nt)
            nextTick = engine.needsTick ? nt + 0.03 : nil
        }
    }
    for f in trace.frames {
        tick(until: f.t)
        sink.now = f.t
        engine.update(f.contacts, now: f.t)
        if engine.needsTick && nextTick == nil { nextTick = f.t + 0.03 }
    }
    tick(until: (trace.frames.last?.t ?? 0) + 2)
    return sink.events
}

// MARK: - Scoring

struct EpisodeResult {
    var intent: String
    var outcome: String
    var pass: Bool
    var latency: Double?        // first scroll or drag after the fingers start moving
    var coverage: Double?       // scrolled distance over the hand's travel
    var jumps = 0
    var backsteps = 0
    var flingWanted = false
    var flung = false
    var trail: Double?          // mean distance between scrolled and finger travel, points
    var roughness: Double?      // mean change between consecutive scroll steps / mean step
    var rawRoughness: Double?   // the same for the finger itself
    var flingRatio: Double?     // fling speed / finger speed at the lift
    var start = 0.0
    var detail = ""
}

/// Each finger's path inside a span, skipping steps longer than `jump` (glitches).
private func paths(_ frames: ArraySlice<Frame>, jump: CGFloat = 150) -> [Int: [(t: Double, p: CGPoint)]] {
    var out: [Int: [(t: Double, p: CGPoint)]] = [:]
    for f in frames {
        for c in f.contacts {
            if let last = out[c.id]?.last, hypot(c.point.x - last.p.x, c.point.y - last.p.y) > jump { continue }
            out[c.id, default: []].append((f.t, c.point))
        }
    }
    return out
}

func score(_ trace: Trace, _ events: [(t: Double, e: BenchEvent)]) -> [EpisodeResult] {
    var results: [EpisodeResult] = []
    var ei = 0
    var fi = 0
    for ep in trace.episodes {
        while ei < events.count && events[ei].t < ep.start { ei += 1 }
        var es: [(t: Double, e: BenchEvent)] = []
        while ei < events.count && events[ei].t < ep.end { es.append(events[ei]); ei += 1 }
        while fi < trace.frames.count && trace.frames[fi].t < ep.start { fi += 1 }
        var fe = fi
        while fe < trace.frames.count && trace.frames[fe].t < ep.end { fe += 1 }
        let ps = paths(trace.frames[fi..<fe])

        var downs = 0, drags = 0, rights = 0
        var scrolls: [CGVector] = [], scrollTimes: [Double] = [], dragTimes: [Double] = []
        var gestures: [String] = []
        var flung = false
        var flingSpeed: Double?
        var doubled = false
        var zoom: CGFloat = 0, pinched = false, rotated = false
        for (t, e) in es {
            switch e {
            case let .down(n): downs += 1; if n >= 2 { doubled = true }
            case .drag: drags += 1; dragTimes.append(t)
            case .up: break
            case .right: rights += 1
            case let .scroll(v): scrolls.append(v); scrollTimes.append(t)
            case let .fling(v): flung = true; flingSpeed = Double(v)
            case let .gesture(g): gestures.append(g)
            case let .pinch(z): zoom += z; pinched = true
            case .rotate: rotated = true
            }
        }
        var outcome: String
        if let g = gestures.first { outcome = g }
        else if pinched { outcome = zoom >= 0 ? "zoom-in" : "zoom-out" }
        else if rotated { outcome = "rotate" }
        else if rights > 0 { outcome = "rightclick" }
        else if downs > 0 && drags > 0 { outcome = "drag" }
        else if doubled { outcome = "double-click" }
        else if downs > 1 { outcome = "two-clicks" }
        else if downs == 1 { outcome = "tap" }
        else if !scrolls.isEmpty { outcome = "scroll" }
        else { outcome = "nothing" }
        if outcome != "scroll" && !scrolls.isEmpty { outcome += "+scroll" }
        if (outcome == "scroll" || gestures.first != nil) && downs > 0 { outcome += "+click" }

        // A long press is meant to make a right click.
        if ep.intent == "long-press" && outcome == "rightclick" { outcome = "long-press" }
        var r = EpisodeResult(intent: ep.intent, outcome: outcome, pass: outcome == ep.intent)
        r.flung = flung
        r.start = ep.start
        // Each finger: when it landed and lifted (ms from the first touch), and how far it went.
        let fingers = ps.sorted { $0.value[0].t < $1.value[0].t }.map { id, path -> String in
            let a = path[0], b = path.last!
            return String(format: "#%d %+.0f..%+.0f ms (%+.0f,%+.0f)", id, (a.t - ep.start) * 1000, (b.t - ep.start) * 1000,
                          b.p.x - a.p.x, b.p.y - a.p.y)
        }
        let counts = trace.frames[fi..<fe].map { String($0.contacts.count) }.joined()
        let evs = es.map { t, e -> String in
            let ms = String(format: "%.0f", (t - ep.start) * 1000)
            switch e {
            case let .down(n): return "down\(n)@\(ms)"
            case .drag: return "drag@\(ms)"
            case .up: return "up@\(ms)"
            case .right: return "right@\(ms)"
            case let .scroll(v): return String(format: "scroll(%.0f,%.0f)@%@", v.dx, v.dy, ms)
            case let .fling(v): return String(format: "fling %.0f@%@", v, ms)
            case let .gesture(g): return "\(g)@\(ms)"
            case let .pinch(z): return String(format: "pinch(%+.3f)@%@", z, ms)
            case let .rotate(d): return String(format: "rotate(%+.1f)@%@", d, ms)
            }
        }
        // Collapse runs of the same kind of event, to keep the line short.
        var compact: [String] = []
        for e in evs {
            let kind = e.prefix(while: { $0 != "(" && $0 != "@" })
            if let last = compact.last, last.hasPrefix(kind + "(") || last.hasPrefix(kind + "@") || last.hasPrefix(kind + "×") {
                let n = (last.split(separator: "×").dropFirst().first.flatMap { Int($0.prefix(while: \.isNumber)) } ?? 1) + 1
                compact[compact.count - 1] = "\(kind)×\(n) from " + (last.contains(" from ") ? String(last.split(separator: " ", maxSplits: 2).last!) : last)
            } else {
                compact.append(e)
            }
        }
        r.detail = fingers.joined(separator: ", ") + "\n      fingers per frame: " + counts + "\n      events: " + compact.joined(separator: " ")

        // When the hand started moving: the first finger 10 points from its start.
        let onset = ps.values.compactMap { path in
            path.first(where: { hypot($0.p.x - path[0].p.x, $0.p.y - path[0].p.y) > 10 })?.t
        }.min()
        let lives = ps.values.filter { $0.count >= 3 }
        if ep.intent == "scroll" {
            if let onset, let first = scrollTimes.first { r.latency = max(0, first - onset) }
            // The hand's travel: the mean displacement of its fingers.
            let moves = lives.map { CGVector(dx: $0.last!.p.x - $0[0].p.x, dy: $0.last!.p.y - $0[0].p.y) }
            if !moves.isEmpty {
                let n = CGFloat(moves.count)
                let travel = CGVector(dx: moves.map(\.dx).reduce(0, +) / n, dy: moves.map(\.dy).reduce(0, +) / n)
                let len2 = travel.dx * travel.dx + travel.dy * travel.dy
                if len2 > 400 {
                    let total = scrolls.reduce(CGVector(dx: 0, dy: 0)) { CGVector(dx: $0.dx + $1.dx, dy: $0.dy + $1.dy) }
                    r.coverage = Double((total.dx * travel.dx + total.dy * travel.dy) / len2)
                    r.backsteps = scrolls.filter { ($0.dx * travel.dx + $0.dy * travel.dy) < 0 && hypot($0.dx, $0.dy) > 2 }.count
                }
            }
            let sizes = scrolls.map { hypot($0.dx, $0.dy) }.sorted()
            if !sizes.isEmpty {
                let median = sizes[sizes.count / 2]
                r.jumps = sizes.filter { $0 > 40 && $0 > 3 * median }.count
            }
            // Fast at the lift: the fastest finger over its last 60 ms.
            let release = lives.compactMap { path -> Double? in
                let end = path.last!
                guard let from = path.last(where: { end.t - $0.t >= 0.04 }), end.t - from.t <= 0.1 else { return nil }
                return Double(hypot(end.p.x - from.p.x, end.p.y - from.p.y)) / (end.t - from.t)
            }.max() ?? 0
            r.flingWanted = release >= 600

            // The finger with the longest path is the reference for feel.
            if let ref = lives.max(by: { $0.count < $1.count }), ref.count >= 5 {
                // Its speed at the lift: least-squares slope over its last 30 ms.
                let end = ref.last!.t
                let tail = ref.filter { end - $0.t <= 0.03 }
                if tail.count >= 3, let speed = slopeSpeed(tail), speed >= 300, let f = flingSpeed {
                    r.flingRatio = f / speed
                }
                // Trail: scrolled travel against the finger's travel while both move.
                var cum = CGVector(dx: 0, dy: 0)
                var cumAt: [(t: Double, v: CGVector)] = []
                for (t, e) in es { if case let .scroll(v) = e { cum.dx += v.dx; cum.dy += v.dy; cumAt.append((t, cum)) } }
                let t0 = ref[0].t
                let base = cumAt.last(where: { $0.t <= t0 })?.v ?? CGVector(dx: 0, dy: 0)
                var gaps: [Double] = []
                var k = 0
                for (t, v) in cumAt where t >= t0 && t <= end {
                    while k + 1 < ref.count && ref[k + 1].t <= t { k += 1 }
                    let fx = ref[k].p.x - ref[0].p.x, fy = ref[k].p.y - ref[0].p.y
                    gaps.append(Double(hypot(fx - (v.dx - base.dx), fy - (v.dy - base.dy))))
                }
                if !gaps.isEmpty { r.trail = gaps.reduce(0, +) / Double(gaps.count) }
                r.roughness = roughnessOf(scrolls)
                r.rawRoughness = roughnessOf(zip(ref.dropFirst(), ref).map { CGVector(dx: $0.p.x - $1.p.x, dy: $0.p.y - $1.p.y) })
            }
        } else if ep.intent == "drag", let onset, let first = dragTimes.first {
            r.latency = max(0, first - onset)
        }
        results.append(r)
    }
    return results
}

/// Speed from a least-squares line through timed points.
func slopeSpeed(_ pts: [(t: Double, p: CGPoint)]) -> Double? {
    let n = Double(pts.count)
    let mt = pts.map(\.t).reduce(0, +) / n
    let vt = pts.map { ($0.t - mt) * ($0.t - mt) }.reduce(0, +)
    guard vt > 0 else { return nil }
    let mx = pts.map { Double($0.p.x) }.reduce(0, +) / n, my = pts.map { Double($0.p.y) }.reduce(0, +) / n
    let sx = pts.map { ($0.t - mt) * (Double($0.p.x) - mx) }.reduce(0, +) / vt
    let sy = pts.map { ($0.t - mt) * (Double($0.p.y) - my) }.reduce(0, +) / vt
    return hypot(sx, sy)
}

/// Mean change between consecutive steps, over the mean step: 0 is perfectly even.
func roughnessOf(_ steps: [CGVector]) -> Double? {
    guard steps.count >= 4 else { return nil }
    let mean = steps.map { Double(hypot($0.dx, $0.dy)) }.reduce(0, +) / Double(steps.count)
    guard mean > 0.5 else { return nil }
    // Second difference: smooth speeding up and slowing down cancel out,
    // frame-to-frame wobble does not.
    var wobble: [Double] = []
    for i in 1..<(steps.count - 1) {
        let x: CGFloat = steps[i + 1].dx - 2 * steps[i].dx + steps[i - 1].dx
        let y: CGFloat = steps[i + 1].dy - 2 * steps[i].dy + steps[i - 1].dy
        wobble.append(Double(hypot(x, y)))
    }
    return wobble.reduce(0, +) / Double(wobble.count) / mean
}

struct Summary {
    var intents: [String: (n: Int, pass: Int, outcomes: [String: Int])] = [:]
    var scrollLatencies: [Double] = []
    var dragLatencies: [Double] = []
    var coverages: [Double] = []
    var scrolls = 0
    var jumps = 0
    var backsteps = 0
    var flingsWanted = 0
    var flingsMissed = 0
    var trails: [Double] = []
    var roughness: [Double] = []
    var rawRoughness: [Double] = []
    var flingRatios: [Double] = []

    init(_ results: [EpisodeResult]) {
        for r in results {
            var entry = intents[r.intent] ?? (0, 0, [:])
            entry.n += 1
            if r.pass { entry.pass += 1 } else { entry.outcomes[r.outcome, default: 0] += 1 }
            intents[r.intent] = entry
            if r.intent == "scroll" {
                scrolls += 1
                if let l = r.latency { scrollLatencies.append(l) }
                if let c = r.coverage { coverages.append(c) }
                jumps += r.jumps
                backsteps += r.backsteps
                if r.flingWanted { flingsWanted += 1; if !r.flung { flingsMissed += 1 } }
                if let x = r.trail { trails.append(x) }
                if let x = r.roughness { roughness.append(x) }
                if let x = r.rawRoughness { rawRoughness.append(x) }
                if let x = r.flingRatio { flingRatios.append(x) }
            } else if r.intent == "drag", let l = r.latency {
                dragLatencies.append(l)
            }
        }
    }

    private func median(_ xs: [Double]) -> Double { xs.isEmpty ? 0 : xs.sorted()[xs.count / 2] }
    private func p90(_ xs: [Double]) -> Double { xs.isEmpty ? 0 : xs.sorted()[min(xs.count - 1, xs.count * 9 / 10)] }

    var failRate: Double {
        let rates = intents.values.map { 1 - Double($0.pass) / Double(max($0.n, 1)) }
        return rates.isEmpty ? 0 : rates.reduce(0, +) / Double(rates.count)
    }
    var missedFlingRate: Double { Double(flingsMissed) / Double(max(flingsWanted, 1)) }

    /// Lower is better. Wrong gestures dominate; then missed flings, jumps,
    /// backward steps and the delay before a scroll or drag follows the hand.
    var score: Double {
        100 * failRate + 30 * missedFlingRate
            + 5 * Double(jumps) / Double(max(scrolls, 1)) + 1 * Double(backsteps) / Double(max(scrolls, 1))
            + median(scrollLatencies) * 1000 / 10 + median(dragLatencies) * 1000 / 20
    }

    func report(_ title: String) -> String {
        var lines = [String(format: "%@  score %.1f", title, score)]
        for (name, e) in intents.sorted(by: { $0.key < $1.key }) {
            let fails = e.outcomes.sorted { $0.value > $1.value }.prefix(3).map { "\($0.key) \($0.value)" }.joined(separator: ", ")
            lines.append(String(format: "  %-18@ %3d/%-3d ok", name as NSString, e.pass, e.n) + (fails.isEmpty ? "" : "   wrong: " + fails))
        }
        if scrolls > 0 {
            lines.append(String(format: "  scroll: delay %.0f ms (p90 %.0f), coverage %.2f, jumps %.2f/scroll, backsteps %.2f/scroll, missed flings %d/%d",
                                median(scrollLatencies) * 1000, p90(scrollLatencies) * 1000, median(coverages),
                                Double(jumps) / Double(scrolls), Double(backsteps) / Double(scrolls), flingsMissed, flingsWanted))
            lines.append(String(format: "  feel: trail %.1f pt (p90 %.1f), jitter %.2f (finger %.2f), fling/finger speed %.2f (p10 %.2f, p90 %.2f, n %d)",
                                median(trails), p90(trails), median(roughness), median(rawRoughness),
                                median(flingRatios), flingRatios.isEmpty ? 0 : flingRatios.sorted()[flingRatios.count / 10],
                                p90(flingRatios), flingRatios.count))
        }
        if !dragLatencies.isEmpty {
            lines.append(String(format: "  drag: delay %.0f ms (p90 %.0f)", median(dragLatencies) * 1000, p90(dragLatencies) * 1000))
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - Panel profile from recordings

/// Measures the panel's habits in recordings, to make the simulation match.
func profile(_ traces: [Trace]) -> (model: PanelModel, text: String) {
    var intervals: [Double] = []
    var fingerFrames = 0, dropouts = 0, glitches = 0, echoes = 0, episodes = 0
    var landings: [Double] = []
    for trace in traces {
        var prev: Frame?
        var seen: [Int: CGPoint] = [:]
        var liftedAt: Double?   // fingers were down, then an empty frame
        for f in trace.frames {
            if let p = prev, !p.contacts.isEmpty, !f.contacts.isEmpty { intervals.append(f.t - p.t) }
            if f.contacts.isEmpty {
                if let p = prev, !p.contacts.isEmpty { liftedAt = f.t }
                seen.removeAll()  // IDs are reused by the next touch
            } else {
                // Fingers back within 0.15 s of a lift, near where one lifted: an echo.
                if let l = liftedAt, f.t - l < 0.15, let p = trace.frames.last(where: { $0.t < l && !$0.contacts.isEmpty }),
                   f.contacts.contains(where: { c in p.contacts.contains { hypot($0.point.x - c.point.x, $0.point.y - c.point.y) < 30 } }) {
                    echoes += 1
                }
                liftedAt = nil
                fingerFrames += f.contacts.count
                for c in f.contacts {
                    if let q = seen[c.id], hypot(c.point.x - q.x, c.point.y - q.y) > 120 { glitches += 1 }
                    // Known, missing from the frame before, which had fingers: a dropout.
                    if let p = prev, seen[c.id] != nil, !p.contacts.isEmpty, !p.contacts.contains(where: { $0.id == c.id }) { dropouts += 1 }
                    seen[c.id] = c.point
                }
            }
            prev = f
        }
        for ep in trace.episodes {
            episodes += 1
            let fs = trace.frames.filter { $0.t >= ep.start && $0.t < ep.end }
            guard let most = fs.map(\.contacts.count).max(), most >= 2,
                  let full = fs.first(where: { $0.contacts.count == most }) else { continue }
            landings.append(full.t - ep.start)
        }
    }
    var m = PanelModel()
    if !intervals.isEmpty { m.frameInterval = intervals.sorted()[intervals.count / 2] }
    if fingerFrames > 0 { m.dropout = Double(dropouts) / Double(fingerFrames) }
    if episodes > 0 {
        m.liftEcho = min(0.5, Double(echoes) / Double(episodes))
        m.liftGlitch = min(0.5, Double(glitches) / Double(episodes))
    }
    let l = landings.sorted()
    let text = String(format: "%d episodes. Frames every %.1f ms (median). Dropouts %.2f%% of finger-frames. Lift echoes %d, glitches %d. ",
                      episodes, m.frameInterval * 1000, m.dropout * 100, echoes, glitches)
        + (l.isEmpty ? "" : String(format: "Multi-finger landing spread: median %.0f ms, p90 %.0f ms, max %.0f ms.",
                                    l[l.count / 2] * 1000, l[min(l.count - 1, l.count * 9 / 10)] * 1000, l.last! * 1000))
    return (m, text)
}

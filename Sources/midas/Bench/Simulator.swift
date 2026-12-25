import CoreGraphics
import Foundation

struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func u(_ a: Double, _ b: Double) -> Double { a + (b - a) * Double(next() >> 11) / Double(1 << 53) }
    mutating func chance(_ p: Double) -> Bool { u(0, 1) < p }
    mutating func normal() -> Double {
        let a = max(u(0, 1), 1e-12), b = u(0, 1)
        return sqrt(-2 * log(a)) * cos(2 * .pi * b)
    }
}

/// How the panel reports fingers. The defaults are guesses; `bench` fits
/// them to recordings when it has some.
struct PanelModel {
    var frameInterval = 0.008
    var noise = 0.6               // points, standard deviation
    var dropout = 0.01            // chance per finger per frame to vanish for 1-3 frames
    var liftEcho = 0.10           // chance a lifted finger is reported once more, 20-60 ms later
    var liftGlitch = 0.05         // chance a lifting finger's last report is back at its start

    var summary: String {
        String(format: "frame %.1f ms, noise %.1f pt, dropout %.1f%%/finger-frame, lift echo %.0f%%, lift glitch %.0f%%",
               frameInterval * 1000, noise, dropout * 100, liftEcho * 100, liftGlitch * 100)
    }
}

/// One finger of a simulated gesture.
private struct Finger {
    var id: Int
    var down: Double
    var up: Double
    var at: (Double) -> CGPoint
}

/// Minimum-jerk position along a stroke, 0...1 for tau 0...1.
private func minJerk(_ tau: Double) -> Double {
    let x = min(max(tau, 0), 1)
    return 10 * pow(x, 3) - 15 * pow(x, 4) + 6 * pow(x, 5)
}

struct Simulator {
    var panel = PanelModel()
    var size = CGSize(width: 1920, height: 1080)
    var rng: SplitMix
    private var nextID = 0
    /// Share of simulated scrolls made with one finger.
    var oneFingerShare = 0.4
    /// How long a long press needs, so simulated ones are held longer.
    var longPressHold = 0.7
    /// Alternate the direction of one-finger flicks: quick back-and-forth.
    var alternate = false
    private var flickDirection: Double?

    init(seed: UInt64, panel: PanelModel) {
        rng = SplitMix(state: seed)
        self.panel = panel
    }

    private mutating func id() -> Int { nextID += 1; return nextID }

    private mutating func spot(margin: CGFloat = 250) -> CGPoint {
        CGPoint(x: rng.u(Double(margin), Double(size.width - margin)), y: rng.u(Double(margin), Double(size.height - margin)))
    }

    /// Fingers landing one after another: mostly close together, sometimes far apart.
    private mutating func stagger(_ wide: Double) -> Double {
        let r = rng.u(0, 1)
        return r < 0.7 ? rng.u(0, wide * 0.35) : r < 0.95 ? rng.u(wide * 0.35, wide) : rng.u(wide, wide * 1.6)
    }

    private mutating func fingers(for intent: String, at t0: Double) -> [Finger] {
        switch intent {
        case "tap":
            let p = spot(), d = CGPoint(x: rng.normal() * 1.5, y: rng.normal() * 1.5)
            let dur = rng.u(0.04, 0.16)
            return [Finger(id: id(), down: t0, up: t0 + dur) { t in
                let k = (t - t0) / dur
                return CGPoint(x: p.x + d.x * k, y: p.y + d.y * k)
            }]
        case "double-click":
            let p = spot(), dur1 = rng.u(0.04, 0.12), gap = rng.u(0.07, 0.2), dur2 = rng.u(0.04, 0.12)
            let q = CGPoint(x: p.x + rng.normal() * 3, y: p.y + rng.normal() * 3)
            return [Finger(id: id(), down: t0, up: t0 + dur1) { _ in p },
                    Finger(id: id(), down: t0 + dur1 + gap, up: t0 + dur1 + gap + dur2) { _ in q }]
        case "drag":
            // Touch and hold, then move: how a drag is made with one-finger scrolling.
            let p = spot(margin: 450), angle = rng.u(0, 2 * .pi), len = rng.u(60, 400)
            let rest = rng.u(0.3, 0.5), dur = rng.u(0.25, 0.8), hold = rng.u(0, 0.1)
            return [Finger(id: id(), down: t0, up: t0 + rest + dur + hold) { t in
                let s = len * minJerk((t - t0 - rest) / dur)
                return CGPoint(x: p.x + cos(angle) * s, y: p.y + sin(angle) * s)
            }]
        case "scroll" where rng.chance(oneFingerShare):
            // One finger, often a quick flick that lifts while still moving.
            let p = spot(margin: 400)
            let moveAt = t0 + rng.u(0, 0.04)
            let dir: Double = flickDirection ?? (rng.chance(0.5) ? 1 : -1)
            if alternate { flickDirection = -dir }
            let quick = rng.chance(0.6)
            let len = quick ? rng.u(40, 250) : rng.u(100, 500)
            let dur = quick ? rng.u(0.06, 0.18) : rng.u(0.15, 0.45)
            let endTau = rng.chance(0.75) ? rng.u(0.5, 0.85) : 1
            let side = rng.normal() * 0.1
            return [Finger(id: id(), down: t0, up: moveAt + dur * endTau) { t in
                let s = len * minJerk((t - moveAt) / dur)
                return CGPoint(x: p.x + s * side, y: p.y + s * dir)
            }]
        case "scroll":
            // Two fingers side by side; the hand often starts moving before
            // the second finger lands, and often lifts while still moving.
            let p = spot(margin: 400), gap = rng.u(50, 110)
            let second = stagger(0.2)
            let moveAt = t0 + rng.u(0.02, 0.12)
            let dir: Double = rng.chance(0.5) ? 1 : -1
            let len = rng.u(80, 500), dur = rng.u(0.12, 0.45), side = rng.normal() * 0.08
            let flick = rng.chance(0.6)
            let endTau = flick ? rng.u(0.55, 0.8) : 1
            let liftAt = moveAt + dur * endTau + (flick ? 0 : rng.u(0, 0.1))
            let liftSpread = rng.chance(0.8) ? rng.u(0, 0.06) : rng.u(0.06, 0.15)
            let hand: (Double) -> CGPoint = { t in
                let s = len * minJerk((t - moveAt) / dur)
                return CGPoint(x: s * side, y: s * dir)
            }
            let first = rng.chance(0.5)
            return [
                Finger(id: id(), down: t0, up: liftAt + (first ? 0 : liftSpread)) { t in
                    let h = hand(t); return CGPoint(x: p.x + h.x, y: p.y + h.y)
                },
                Finger(id: id(), down: t0 + second, up: liftAt + (first ? liftSpread : 0)) { t in
                    let h = hand(t); return CGPoint(x: p.x + gap + h.x, y: p.y + h.y)
                },
            ]
        case "zoom-in", "zoom-out":
            // Two fingers spreading (zoom in) or closing; often one finger
            // stays nearly put while the other moves, and the hand drifts.
            let p = spot(margin: 450), angle = rng.u(0, 2 * .pi)
            let near = rng.u(25, 70), far = near + rng.u(60, 220)
            let (from, to) = intent == "zoom-in" ? (near, far) : (far, near)
            let anchored = rng.chance(0.4)
            let second = stagger(0.12)
            let moveAt = t0 + second + rng.u(0.01, 0.08), dur = rng.u(0.2, 0.6)
            let drift = CGPoint(x: rng.normal() * 12, y: rng.normal() * 12)
            let liftAt = moveAt + dur + rng.u(0, 0.15)
            let ux = cos(angle), uy = sin(angle)
            func spacing(_ t: Double) -> Double { from + (to - from) * minJerk((t - moveAt) / dur) }
            func driftAt(_ t: Double) -> CGPoint {
                let k = minJerk((t - moveAt) / dur)
                return CGPoint(x: drift.x * k, y: drift.y * k)
            }
            // Anchored: finger A stays (plus drift) and B moves; otherwise both
            // move apart from the middle.
            let a = Finger(id: id(), down: t0, up: liftAt + rng.u(0, 0.04)) { t in
                let d = driftAt(t), s = anchored ? from / 2 : spacing(t) / 2
                return CGPoint(x: p.x - ux * s + d.x, y: p.y - uy * s + d.y)
            }
            let b = Finger(id: id(), down: t0 + second, up: liftAt + rng.u(0, 0.04)) { t in
                let d = driftAt(t), s = anchored ? spacing(t) - from / 2 : spacing(t) / 2
                return CGPoint(x: p.x + ux * s + d.x, y: p.y + uy * s + d.y)
            }
            return [a, b]
        case "rotate":
            // Two fingers turning 25-90 degrees about their middle, or about
            // one finger that stays put, with some drift and spread change.
            let p = spot(margin: 450), a0 = rng.u(0, 2 * .pi)
            let turn = rng.u(25, 90) * .pi / 180 * (rng.chance(0.5) ? 1 : -1)
            let gap = rng.u(60, 140), spreadBy = rng.u(-0.1, 0.1)
            let pivot = rng.chance(0.4)
            let second = stagger(0.12)
            let moveAt = t0 + second + rng.u(0.01, 0.08), dur = rng.u(0.25, 0.6)
            let liftAt = moveAt + dur + rng.u(0, 0.15)
            func pose(_ t: Double) -> (CGPoint, CGPoint) {
                let k = minJerk((t - moveAt) / dur)
                let a = a0 + turn * k, g = gap * (1 + spreadBy * k)
                let u = CGPoint(x: cos(a) * g, y: sin(a) * g)
                if pivot { return (p, CGPoint(x: p.x + u.x, y: p.y + u.y)) }
                return (CGPoint(x: p.x - u.x / 2, y: p.y - u.y / 2), CGPoint(x: p.x + u.x / 2, y: p.y + u.y / 2))
            }
            return [Finger(id: id(), down: t0, up: liftAt + rng.u(0, 0.04)) { pose($0).0 },
                    Finger(id: id(), down: t0 + second, up: liftAt + rng.u(0, 0.04)) { pose($0).1 }]
        case "long-press":
            // One finger held still, with a little tremor, then lifted.
            let p = spot(), dur = longPressHold + rng.u(0.2, 0.7)
            return [Finger(id: id(), down: t0, up: t0 + dur) { t in
                CGPoint(x: p.x + sin(t * 37) * 1.5, y: p.y + cos(t * 23) * 1.5)
            }]
        case "rightclick":
            let p = spot(), gap = rng.u(50, 100), dur = rng.u(0.06, 0.18), second = rng.u(0, 0.05)
            return [Finger(id: id(), down: t0, up: t0 + dur) { _ in p },
                    Finger(id: id(), down: t0 + second, up: t0 + dur + rng.u(0, 0.03)) { _ in CGPoint(x: p.x + gap, y: p.y) }]
        default:
            // three/four/five-swipe-<dir> and -tap.
            let words = intent.split(separator: "-")
            let n = ["three": 3, "four": 4, "five": 5][String(words.first ?? "")] ?? 3
            let p = spot(margin: 450), gap = rng.u(35, 55)
            let isTap = words.last == "tap"
            let (dx, dy): (Double, Double) = ["left": (-1, 0), "right": (1, 0), "up": (0, -1), "down": (0, 1)][String(words.last ?? "")] ?? (0, 0)
            let len = rng.u(150, 300), moveAt = t0 + rng.u(0.03, 0.12), dur = rng.u(0.2, 0.4)
            let end = isTap ? t0 + rng.u(0.08, 0.2) : moveAt + dur + rng.u(0, 0.05)
            return (0..<n).map { i in
                let lands = i == 0 ? 0 : stagger(isTap ? 0.08 : 0.15)
                return Finger(id: id(), down: t0 + lands, up: end + rng.u(0, 0.04)) { t in
                    let s = isTap ? 0 : len * minJerk((t - moveAt) / dur)
                    return CGPoint(x: p.x + Double(i) * gap + dx * s, y: p.y + dy * s)
                }
            }
        }
    }

    /// A trace of `count` gestures per intent, in random order. `pause` is the
    /// time between gestures; a short pause makes quick repeated scrolls.
    mutating func trace(name: String, intents: [String], count: Int, pause: ClosedRange<Double>) -> Trace {
        var order: [String] = []
        for i in intents { order += Array(repeating: i, count: count) }
        order.shuffle(using: &rng)
        var frames: [Frame] = []
        var episodes: [Episode] = []
        var t = 1.0
        for what in order {
            let fs = fingers(for: what, at: t)
            let start = t
            let end = fs.map(\.up).max() ?? t
            var dropped: [Int: Int] = [:]
            var glitching: Set<Int> = []
            for f in fs where rng.chance(panel.liftGlitch) { glitching.insert(f.id) }
            var ft = start
            while ft < end {
                var cs: [Contact] = []
                for f in fs where f.down <= ft && ft < f.up {
                    if let left = dropped[f.id], left > 0 { dropped[f.id] = left - 1; continue }
                    if rng.chance(panel.dropout) { dropped[f.id] = Int(rng.u(0, 2.99)); continue }
                    var p = f.at(ft)
                    if glitching.contains(f.id) && ft + panel.frameInterval >= f.up { p = f.at(f.down) }
                    p.x += rng.normal() * panel.noise
                    p.y += rng.normal() * panel.noise
                    cs.append(Contact(id: f.id, point: p))
                }
                frames.append(Frame(t: ft, contacts: cs))
                ft += panel.frameInterval * rng.u(0.85, 1.15)
            }
            frames.append(Frame(t: end, contacts: []))
            if rng.chance(panel.liftEcho), let f = fs.max(by: { $0.up < $1.up }) {
                let te = end + rng.u(0.02, 0.06)
                frames.append(Frame(t: te, contacts: [Contact(id: f.id, point: f.at(f.up))]))
                frames.append(Frame(t: te + panel.frameInterval, contacts: []))
            }
            t = end + rng.u(pause.lowerBound, pause.upperBound)
            episodes.append(Episode(intent: what, start: start, end: t))
        }
        return Trace(name: name, size: size, frames: frames, episodes: episodes)
    }
}

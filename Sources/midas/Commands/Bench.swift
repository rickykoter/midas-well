import CoreGraphics
import Foundation

// A test bed for the gesture engine: replays recorded or simulated touches
// through it, scores what it made of each touch, and sweeps its settings.

func bench() {
    let sweep = flag("--sweep")
    let failures = flag("--failures")
    let verbose = flag("--verbose")
    let configPath = option("--config") ?? ConfigFile.defaultPath
    let seed = UInt64(option("--seed") ?? "1") ?? 1
    let syntheticCount = option("--synthetic").map { Int($0) ?? 40 }
    let files = args
    args.removeAll()

    let actions: GestureActions
    do { actions = try GestureActions(path: configPath) } catch { fail("\(error)") }
    let current = EngineSettings(actions: actions)

    var traces: [Trace] = []
    for f in files {
        do { traces.append(try loadRecording(f)) } catch { fail("\(f): \(error)") }
        let what = intent(ofFile: f)
        if !knownIntents.contains(what) {
            fail("\(f): the file name must start with what the touches were meant to be, one of: " + knownIntents.joined(separator: ", "))
        }
    }
    var panel = PanelModel()
    if !traces.isEmpty {
        let p = profile(traces)
        print("Panel, from the recordings: " + p.text)
        panel = p.model
    }
    if traces.isEmpty || syntheticCount != nil {
        let n = syntheticCount ?? 40
        var sim = Simulator(seed: seed, panel: panel)
        sim.longPressHold = current.longPressRightClick
        if let first = traces.first { sim.size = first.size }
        // Pinches only when pinching is on; with it off they would all fail.
        let zooms = (current.pinchDistance > 0 ? ["zoom-in", "zoom-out"] : []) + (current.rotateDistance > 0 ? ["rotate"] : [])
            + (current.longPressRightClick > 0 ? ["long-press"] : [])
        traces.append(sim.trace(name: "simulated mix", intents: ["tap", "double-click", "drag", "scroll", "rightclick"] + zooms + ["three-swipe-left", "three-swipe-up", "three-tap", "four-tap"],
                                count: n, pause: 0.45...0.9))
        traces.append(sim.trace(name: "simulated quick scrolls", intents: ["scroll"], count: n * 2, pause: 0.12...0.4))
        traces.append(sim.trace(name: "simulated taps after scrolls", intents: ["scroll", "tap"], count: n, pause: 0.3...0.7))
        var flicks = sim
        flicks.oneFingerShare = 1
        flicks.alternate = true
        traces.append(flicks.trace(name: "simulated one-finger flicks back and forth", intents: ["scroll"], count: n * 2, pause: 0.05...0.25))
        print("Simulated panel: " + panel.summary + String(format: ". %d gestures.", traces.suffix(4).map(\.episodes.count).reduce(0, +)))
    }

    func evaluate(_ s: EngineSettings) -> Summary {
        Summary(traces.flatMap { score($0, replay($0, settings: s, minFlingSpeed: actions.minFlingSpeed)) })
    }

    let base = evaluate(current)
    print("")
    print(base.report("Current settings {\(current.json)}"))
    if failures || verbose {
        for t in traces {
            let rs = score(t, replay(t, settings: current, minFlingSpeed: actions.minFlingSpeed))
            let t0 = t.frames.first?.t ?? 0
            for (i, r) in rs.enumerated() where !r.pass || (r.flingWanted && !r.flung) || r.backsteps > 0 {
                let what = r.pass ? (r.backsteps > 0 ? "\(r.backsteps) backward scroll steps" : "no fling after a fast release") : "got " + r.outcome
                print(String(format: "\n%@ #%d at %.2f s: meant %@, %@", t.name, i + 1, r.start - t0, r.intent, what))
                print("      " + r.detail)
            }
        }
    }
    if verbose {
        for t in traces { print(""); print(Summary(score(t, replay(t, settings: current, minFlingSpeed: actions.minFlingSpeed))).report(t.name)) }
    }
    guard sweep else {
        print("\nRun with --sweep to try other settings.")
        return
    }

    // Echo and glitch handling stay as configured: sweep them only if the
    // recordings show the panel doing either.
    var grid: [EngineSettings] = []
    for lw in [0.04, 0.06, 0.08, 0.12] {
        for hd in [0.25, 0.35, 0.5] {
            for sl in [5.0, 8.0, 12.0] as [CGFloat] {
                for sm in [0.35, 0.5, 0.75, 1.0] as [CGFloat] {
                    for sd in [60.0, 75.0, 90.0] as [CGFloat] {
                        var s = current
                        s.landingWindow = lw; s.holdDelay = hd; s.slop = sl
                        s.scrollSmoothing = sm; s.swipeDistance = sd
                        grid.append(s)
                    }
                }
            }
        }
    }
    print("\nTrying \(grid.count) settings...")
    var scores = [Double](repeating: .infinity, count: grid.count)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: grid.count) { i in
        let s = evaluate(grid[i]).score
        lock.lock(); scores[i] = s; lock.unlock()
    }
    let ranked = grid.indices.sorted { scores[$0] < scores[$1] }
    print("\nBest five:")
    for i in ranked.prefix(5) { print(String(format: "  %.1f  {%@}", scores[i], grid[i].json)) }
    let best = grid[ranked[0]]
    print("")
    print(evaluate(best).report("Best {\(best.json)}"))
    print("\nTo use it, put these keys in \(configPath):\n  \(best.json)")
}

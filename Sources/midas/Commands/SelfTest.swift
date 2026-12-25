import CoreGraphics
import Foundation

func selftest() -> Never {
    var failures = 0

    func check(_ name: String, _ expected: [String], _ body: (GestureEngine) -> Void) {
        let sink = LogSink()
        sink.echo = false
        let engine = GestureEngine(sink: sink)
        body(engine)
        let ok = sink.log == expected
        print((ok ? "ok    " : "FAIL  ") + name)
        if !ok {
            failures += 1
            print("  expected \(expected)\n  got      \(sink.log)")
        }
    }
    func c(_ id: Int, _ x: CGFloat, _ y: CGFloat) -> Contact { Contact(id: id, point: CGPoint(x: x, y: y)) }

    check("tap clicks at the touch point", ["move (100,100)", "down (100,100) x1", "up (100,100) x1"]) { e in
        e.update([c(0, 100, 100)], now: 0)
        e.update([c(0, 102, 101)], now: 0.03)  // jitter inside the slop
        e.update([], now: 0.06)
    }
    check("second tap nearby is a double click",
          ["move (100,100)", "down (100,100) x1", "up (100,100) x1", "move (104,100)", "down (104,100) x2", "up (104,100) x2"]) { e in
        e.update([c(0, 100, 100)], now: 0)
        e.update([], now: 0.05)
        e.update([c(0, 104, 100)], now: 0.20)
        e.update([], now: 0.25)
    }
    check("moving past the slop drags from the start point",
          ["move (100,100)", "down (100,100) x1", "drag (130,100)", "drag (160,120)", "up (160,120) x1"]) { e in
        e.landingWindow = 0  // timing tested separately below
        e.update([c(0, 100, 100)], now: 0)
        e.update([c(0, 130, 100)], now: 0.02)
        e.update([c(0, 160, 120)], now: 0.04)
        e.update([], now: 0.06)
    }
    check("holding still presses after the delay", ["move (50,50)", "down (50,50) x1", "up (50,50) x1"]) { e in
        e.update([c(0, 50, 50)], now: 0)
        e.tick(now: 0.05)  // too early, nothing happens
        e.tick(now: 0.20)
        e.update([], now: 1.0)
    }
    check("two fingers scroll and never click", ["move (100,100)", "move (150,100)", "scroll 0,40", "scroll 0,20", "scroll 0,20", "fling 0,1000"]) { e in
        e.landingWindow = 0  // timing tested separately below
        e.update([c(0, 100, 100)], now: 0)
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0.02)
        e.update([c(0, 100, 140), c(1, 200, 140)], now: 0.04)
        e.update([c(0, 100, 160), c(1, 200, 160)], now: 0.06)
        e.update([c(0, 100, 180), c(1, 200, 180)], now: 0.08)
        e.update([c(1, 200, 180)], now: 0.10)  // one finger lifts first
        e.update([], now: 0.12)
    }
    check("fingers that turn around before lifting do not fling", ["move (150,100)", "scroll 0,40", "scroll 0,20", "scroll 0,-5"]) { e in
        e.landingWindow = 0  // timing tested separately below
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([c(0, 100, 140), c(1, 200, 140)], now: 0.02)
        e.update([c(0, 100, 160), c(1, 200, 160)], now: 0.04)
        e.update([c(0, 100, 155), c(1, 200, 155)], now: 0.06)
        e.update([], now: 0.08)
    }
    check("two fingers spreading zoom in, with no scroll or click",
          ["move (150,100)", "pinch begin (150,100)", "pinch +0.200", "pinch +0.167", "pinch +0.071", "pinch end"]) { e in
        e.scrollSmoothing = 1
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([c(0, 90, 100), c(1, 210, 100)], now: 0.02)    // spread 20: a pinch
        e.update([c(0, 80, 100), c(1, 220, 100)], now: 0.04)
        e.update([c(0, 75, 101), c(1, 225, 101)], now: 0.06)
        e.update([c(0, 75, 101), c(1, 225, 101)], now: 0.08)    // still: no step
        e.update([], now: 0.10)
    }
    check("one finger still, the other closing in, zooms out",
          ["move (150,100)", "pinch begin (150,100)", "pinch -0.250", "pinch -0.200", "pinch end"]) { e in
        e.scrollSmoothing = 1
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([c(0, 100, 100), c(1, 175, 100)], now: 0.02)
        e.update([c(0, 100, 100), c(1, 160, 100)], now: 0.04)
        e.update([c(1, 160, 100)], now: 0.06)                    // a finger drops out: wait
        e.update([], now: 0.08)
    }
    check("a two-finger scroll whose spacing wobbles does not zoom",
          ["move (150,100)", "scroll 2,40", "scroll 0,40", "scroll 1,40", "fling 38,2000"]) { e in
        e.landingWindow = 0
        e.scrollSmoothing = 1
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([c(0, 98, 140), c(1, 206, 140)], now: 0.02)
        e.update([c(0, 96, 180), c(1, 208, 180)], now: 0.04)
        e.update([c(0, 95, 220), c(1, 212, 220)], now: 0.06)
        e.update([], now: 0.07)
    }
    check("once a scroll has started, spreading the fingers does not zoom",
          ["move (150,100)", "scroll 0,40"]) { e in
        e.landingWindow = 0
        e.scrollSmoothing = 1
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([c(0, 100, 140), c(1, 200, 140)], now: 0.02)
        e.update([c(0, 70, 140), c(1, 230, 140)], now: 0.04)
        e.update([], now: 0.20)
    }
    check("pinchDistance 0 turns pinching off", ["move (150,100)"]) { e in
        e.landingWindow = 0
        e.pinchDistance = 0
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([c(0, 80, 100), c(1, 220, 100)], now: 0.02)
        e.update([], now: 0.50)
    }
    check("two fingers twisting rotate, with no scroll or zoom",
          ["move (150,100)", "rotate begin (150,100)", "rotate -13.5", "rotate -13.6", "rotate end"]) { e in
        e.rotateDistance = 20
        e.scrollSmoothing = 1
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        // Each finger moves 12 pt around the middle: about 13.5 degrees clockwise.
        e.update([c(0, 100, 88), c(1, 200, 112)], now: 0.02)
        e.update([c(0, 103, 76), c(1, 197, 124)], now: 0.04)
        e.update([], now: 0.06)
    }
    check("one finger turning about the other rotates",
          ["move (150,100)", "rotate begin (150,100)", "rotate +17.4", "rotate end"]) { e in
        e.rotateDistance = 20
        e.scrollSmoothing = 1
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([c(0, 100, 100), c(1, 196, 70)], now: 0.02)
        e.update([], now: 0.04)
    }
    check("spreading with a little twist zooms and does not rotate",
          ["move (150,100)", "pinch begin (150,100)", "pinch +0.302", "pinch end"]) { e in
        e.rotateDistance = 20
        e.scrollSmoothing = 1
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([c(0, 85, 96), c(1, 215, 104)], now: 0.02)
        e.update([], now: 0.04)
    }
    check("long press right-clicks, and the lift does nothing more", ["move (100,100)", "right (100,100)"]) { e in
        e.holdDelay = 0.25
        e.longPressRightClick = 0.7
        e.update([c(0, 100, 100)], now: 0)
        e.tick(now: 0.3)   // past the hold: no press
        e.update([c(0, 101, 100)], now: 0.5)
        e.tick(now: 0.72)
        e.update([], now: 0.9)
    }
    check("with long press on, holding then moving still drags",
          ["move (100,100)", "down (100,100) x1", "drag (140,100)", "up (140,100) x1"]) { e in
        e.holdDelay = 0.25
        e.longPressRightClick = 0.7
        e.oneFingerScroll = true
        e.update([c(0, 100, 100)], now: 0)
        e.tick(now: 0.3)
        e.update([c(0, 140, 100)], now: 0.4)
        e.update([], now: 0.5)
    }
    check("with long press on, a short hold then lift is a click",
          ["move (100,100)", "down (100,100) x1", "up (100,100) x1"]) { e in
        e.holdDelay = 0.25
        e.longPressRightClick = 0.7
        e.update([c(0, 100, 100)], now: 0)
        e.tick(now: 0.3)
        e.update([], now: 0.45)
    }
    check("cancel (pause) ends a scroll with no fling, and a held finger with no click",
          ["move (150,100)", "scroll 0,40", "scroll 0,40", "move (300,300)"]) { e in
        e.landingWindow = 0
        e.scrollSmoothing = 1
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([c(0, 100, 140), c(1, 200, 140)], now: 0.02)
        e.update([c(0, 100, 180), c(1, 200, 180)], now: 0.04)
        e.cancel()
        e.update([c(2, 300, 300)], now: 0.5)
        e.cancel()
        e.update([], now: 0.6)
    }
    do {
        // Per-app overrides parse, list, and leave the global actions alone.
        let path = NSTemporaryDirectory() + "midas-selftest-\(getpid()).json"
        try? #"{"apps": {"com.brave.Browser": {"three-swipe-left": "cmd+[", "three-tap": "none"}}, "gestures": {"edge-bottom": "keyboard"}}"#
            .write(toFile: path, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(atPath: path) }
        let a = try? GestureActions(path: path)
        let listed = a?.appOverrides.filter { $0.app == "com.brave.browser" }.map { "\($0.app) \($0.gesture) \($0.action)" } ?? []
        let ok = listed == ["com.brave.browser three-swipe-left cmd+[", "com.brave.browser three-tap (nothing)"]
            && a?.describeGlobal("three-swipe-left") == "app-switcher" && a?.describeGlobal("edge-bottom") == "keyboard"
        print((ok ? "ok    " : "FAIL  ") + "per-app overrides parse, and the global actions stay")
        if !ok { failures += 1; print("  got \(listed)") }
        try? #"{"apps": {"Safari": {"six-tap": "cmd+["}}}"#.write(toFile: path, atomically: true, encoding: .utf8)
        let bad = (try? GestureActions(path: path)) == nil
        print((bad ? "ok    " : "FAIL  ") + "an unknown gesture in an app override is an error")
        if !bad { failures += 1 }
    }
    func expect(_ name: String, _ ok: Bool) {
        print((ok ? "ok    " : "FAIL  ") + name)
        if !ok { failures += 1 }
    }
    do {
        // Unplugging and replugging: the ID changes, the hardware does not.
        func d(_ id: UInt32, _ name: String, _ model: UInt32, builtIn: Bool = false) -> DisplayInfo {
            DisplayInfo(id: id, name: name, hardware: .init(vendor: 1, model: model, serial: 0), isBuiltIn: builtIn)
        }
        let laptop = d(1, "Built-in", 1, builtIn: true), desk = d(2, "Desk", 2), touch = d(3, "Touch", 3), back = d(7, "Touch", 3)
        // The desk monitor comes back under the touch screen's old ID.
        let deskOnOldID = d(3, "Desk", 2)
        for query in ["touch", "3"] {
            var p = DisplayPicker(query: query)
            expect("display \"\(query)\": found, gone while unplugged, found again under a new ID",
                   p.pick(from: [laptop, desk, touch], touchConnected: true) == touch
                       && p.pick(from: [laptop, deskOnOldID], touchConnected: true) == nil
                       && p.pick(from: [laptop, deskOnOldID, back], touchConnected: true) == back)
        }
        var p = DisplayPicker(query: nil)
        expect("no display set: waits for the touch screen, takes the only external display, and never another one",
               p.pick(from: [laptop, touch], touchConnected: false) == nil
                   && p.pick(from: [laptop, desk, touch], touchConnected: true) == nil
                   && p.pick(from: [laptop, touch], touchConnected: true) == touch
                   && p.pick(from: [laptop, desk], touchConnected: true) == nil
                   && p.pick(from: [laptop, desk, back], touchConnected: true) == back)
    }
    do {
        let dir = NSTemporaryDirectory() + "midas-selftest-\(getpid())"
        let path = dir + "/gestures.json", link = dir + "/link.json"
        let fm = FileManager.default
        try? fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(atPath: dir) }
        try? ConfigFile.ensureExists(at: path)
        expect("the default config file loads", (try? GestureActions(path: path)) != nil)
        try? fm.setAttributes([.posixPermissions: 0o666], ofItemAtPath: path)
        expect("a config other users can write is refused", (try? GestureActions(path: path)) == nil)
        try? fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
        try? fm.setAttributes([.posixPermissions: 0o777], ofItemAtPath: dir)
        expect("a config in a folder other users can write is refused", (try? GestureActions(path: path)) == nil)
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir)
        try? fm.createSymbolicLink(atPath: link, withDestinationPath: path)
        try? ConfigFile.set("switcherStep", to: 0, at: link)
        expect("a setting written through a symlink keeps the link, and is brought into range",
               (try? fm.destinationOfSymbolicLink(atPath: link)) != nil && (try? GestureActions(path: path))?.switcherStep == 10)
    }
    do {
        // A command must answer for its own privacy permissions, not use ours.
        typealias ResponsibleFn = @convention(c) (pid_t) -> pid_t
        let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        let pid = try? Shell.run("sleep 2")
        let responsible = symbol.flatMap { s in pid.map { unsafeBitCast(s, to: ResponsibleFn.self)($0) } }
        expect("a shell command runs without midas's privacy permissions", pid != nil && responsible == pid)
    }
    check("two-finger tap is a right click", ["move (150,100)", "right (150,100)"]) { e in
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([], now: 0.1)
    }
    check("a second finger during a drag is ignored",
          ["move (10,10)", "down (10,10) x1", "drag (60,10)", "drag (90,10)", "up (90,10) x1"]) { e in
        e.landingWindow = 0  // timing tested separately below
        e.update([c(0, 10, 10)], now: 0)
        e.update([c(0, 60, 10)], now: 0.02)
        e.update([c(0, 90, 10), c(1, 300, 300)], now: 0.04)
        e.update([c(1, 300, 300)], now: 0.06)
        e.update([], now: 0.08)
    }

    check("a jump in a two-finger scroll is dropped", ["move (150,100)", "scroll 0,-20", "scroll 0,-20"]) { e in
        e.landingWindow = 0  // timing tested separately below
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([c(0, 100, 80), c(1, 200, 80)], now: 0.02)
        e.update([c(0, 100, 80), c(1, 500, 80)], now: 0.04)  // finger 1 reported at a stale point
        e.update([c(0, 100, 60), c(1, 500, 60)], now: 0.06)
        e.update([], now: 0.08)
    }
    check("a jump cannot fire a three-finger swipe", []) { e in
        e.update([c(0, 100, 100), c(1, 150, 100), c(2, 200, 100)], now: 0)
        e.update([c(0, 100, 100), c(1, 150, 100), c(2, 600, 100)], now: 0.05)
        e.update([], now: 0.5)
    }
    do {
        let sink = LogSink()
        sink.echo = false
        sink.isSwitcher = { $0.hasPrefix("three-swipe") || $0 == "edge-left" }
        let e = GestureEngine(sink: sink)
        e.update([c(0, 100, 100), c(1, 150, 100), c(2, 200, 100)], now: 0)
        e.update([c(0, 200, 100), c(1, 250, 100), c(2, 300, 100)], now: 0.05)   // +100: opens, next
        e.update([c(0, 290, 100), c(1, 340, 100), c(2, 390, 100)], now: 0.10)   // +90 more: nothing yet
        e.update([c(0, 310, 100), c(1, 360, 100), c(2, 410, 100)], now: 0.15)   // +110 from anchor: next
        e.update([c(0, 200, 100), c(1, 250, 100), c(2, 300, 100)], now: 0.25)   // back 110: previous
        e.update([c(1, 250, 100)], now: 0.30)                                   // lifting
        e.update([], now: 0.35)                                                 // pick
        let want = ["gesture three-swipe-right", "switcher next", "switcher next", "switcher previous", "switcher pick"]
        let ok = sink.log == want
        print((ok ? "ok    " : "FAIL  ") + "three-finger swipe opens the app switcher, sliding steps through it, lifting picks")
        if !ok { failures += 1; print("  expected \(want)\n  got      \(sink.log)") }
    }
    do {
        let sink = LogSink()
        sink.echo = false
        sink.isSwitcher = { $0 == "edge-left" }
        let e = GestureEngine(sink: sink)
        e.bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        e.update([c(0, 5, 400)], now: 0)
        e.update([c(0, 70, 400)], now: 0.05)
        e.update([c(0, 175, 400)], now: 0.10)
        e.update([], now: 0.15)
        let want = ["move (5,400)", "gesture edge-left", "switcher next", "switcher next", "switcher pick"]
        let ok = sink.log == want
        print((ok ? "ok    " : "FAIL  ") + "edge swipe can open the app switcher too")
        if !ok { failures += 1; print("  expected \(want)\n  got      \(sink.log)") }
    }
    check("fingers that stop before lifting do not fling", ["move (150,100)", "scroll 0,40"]) { e in
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([c(0, 100, 140), c(1, 200, 140)], now: 0.02)
        e.update([c(0, 100, 140), c(1, 200, 140)], now: 0.30)  // rest
        e.update([], now: 0.35)
    }
    do {
        let sink = LogSink()
        sink.echo = false
        sink.flinging = true
        let e = GestureEngine(sink: sink)
        e.update([c(0, 100, 100)], now: 0)
        e.update([], now: 0.05)
        let ok = sink.log == ["move (100,100)"]
        print((ok ? "ok    " : "FAIL  ") + "a tap that stops a momentum scroll does not click")
        if !ok { failures += 1; print("  got \(sink.log)") }
    }
    check("fingers landing 60 ms apart while moving make a three-finger swipe", ["move (100,300)", "move (175,300)", "gesture three-swipe-right"]) { e in
        e.update([c(0, 100, 300)], now: 0)
        e.update([c(0, 130, 300)], now: 0.03)                                   // already moving
        e.update([c(0, 150, 300), c(1, 200, 300)], now: 0.06)
        e.update([c(0, 170, 300), c(1, 220, 300), c(2, 270, 300)], now: 0.10)  // third lands late
        e.update([c(0, 230, 300), c(1, 280, 300), c(2, 330, 300)], now: 0.16)
        e.update([c(0, 290, 300), c(1, 340, 300), c(2, 390, 300)], now: 0.22)
        e.update([], now: 0.3)
    }
    check("a finger that moves before the second lands still scrolls, with no click",
          ["move (100,300)", "move (175,290)", "scroll 0,-60", "scroll 0,-30"]) { e in
        e.update([c(0, 100, 300)], now: 0)
        e.update([c(0, 100, 280)], now: 0.03)                                   // 20 px before the second lands
        e.update([c(0, 100, 280), c(1, 250, 300)], now: 0.07)
        e.update([c(0, 100, 250), c(1, 250, 270)], now: 0.10)
        e.update([c(0, 100, 220), c(1, 250, 240)], now: 0.13)                  // window over: held-back scroll
        e.update([c(0, 100, 190), c(1, 250, 210)], now: 0.16)
        e.update([c(0, 100, 190), c(1, 250, 210)], now: 0.50)                  // rest, so no fling
        e.update([], now: 0.55)
    }
    check("a quick two-finger flick inside the window still scrolls", ["move (150,300)", "scroll 0,-60", "fling 0,-1000"]) { e in
        e.update([c(0, 100, 300), c(1, 200, 300)], now: 0)
        e.update([c(0, 100, 280), c(1, 200, 280)], now: 0.02)
        e.update([c(0, 100, 260), c(1, 200, 260)], now: 0.04)
        e.update([c(0, 100, 240), c(1, 200, 240)], now: 0.06)
        e.update([], now: 0.08)
    }
    check("a quick one-finger drag inside the window is still a drag",
          ["move (100,100)", "down (100,100) x1", "drag (140,100)", "up (140,100) x1"]) { e in
        e.update([c(0, 100, 100)], now: 0)
        e.update([c(0, 140, 100)], now: 0.05)
        e.update([], now: 0.08)
    }
    check("a glitch frame does not move a drag", ["move (100,100)", "down (100,100) x1", "drag (150,100)", "drag (250,100)", "drag (300,100)", "up (300,100) x1"]) { e in
        e.landingWindow = 0
        e.update([c(0, 100, 100)], now: 0)
        e.update([c(0, 150, 100)], now: 0.02)
        e.update([c(0, 250, 100)], now: 0.04)
        e.update([c(0, 300, 100)], now: 0.06)
        e.update([c(0, 100, 100)], now: 0.08)  // lifting finger reported back at its start
        e.update([], now: 0.10)
    }
    check("a touch right after a drag ends is not a double click",
          ["move (100,100)", "down (100,100) x1", "drag (150,100)", "up (150,100) x1", "move (152,100)", "down (152,100) x1", "up (152,100) x1"]) { e in
        e.landingWindow = 0
        e.update([c(0, 100, 100)], now: 0)
        e.update([c(0, 150, 100)], now: 0.02)
        e.update([], now: 0.04)
        e.update([c(0, 152, 100)], now: 0.20)
        e.update([], now: 0.24)
    }
    check("a finger dropping out of three does not fire a swipe", []) { e in
        e.update([c(0, 100, 100), c(1, 200, 100), c(2, 300, 100)], now: 0)
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0.05)                 // finger 2 drops out
        e.update([c(0, 100, 100), c(1, 200, 100), c(2, 300, 100)], now: 0.10) // and returns
        e.update([c(0, 160, 100), c(1, 260, 100), c(2, 360, 100)], now: 0.20) // real move: 60
        e.update([], now: 0.6)
    }
    check("travel while a finger is dropped out still counts toward a swipe", ["gesture three-swipe-up"]) { e in
        e.update([c(0, 100, 300), c(1, 200, 300), c(2, 300, 300)], now: 0)
        e.update([c(0, 100, 300), c(1, 200, 300)], now: 0.03)                 // finger 2 drops out
        e.update([c(0, 100, 240), c(1, 200, 240)], now: 0.06)                 // hand moves up 60
        e.update([c(0, 100, 180), c(1, 200, 180), c(2, 300, 180)], now: 0.09) // finger 2 back, up 120 in all
        e.update([], now: 0.12)  // fires on the return frame, no more frames needed
    }
    check("a dropout with travel, then a lift, is not a tap", []) { e in
        e.update([c(0, 100, 300), c(1, 200, 300), c(2, 300, 300)], now: 0)
        e.update([c(0, 100, 300), c(1, 200, 300)], now: 0.03)
        e.update([c(0, 100, 260), c(1, 200, 260)], now: 0.06)
        e.update([], now: 0.09)
    }
    check("a second finger after the hold press turns it into a scroll", [
        "move (100,100)", "down (100,100) x1", "up (100,100) x1", "move (150,100)", "scroll 0,20", "scroll 0,20", "scroll 0,40"]) { e in
        e.landingWindow = 0
        e.scrollSmoothing = 1
        e.update([c(0, 100, 100)], now: 0)
        e.tick(now: 0.36)                                  // hold press
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0.40) // second finger lands late
        e.update([c(0, 100, 120), c(1, 200, 120)], now: 0.42)
        e.update([c(0, 100, 140), c(1, 200, 140)], now: 0.44)
        e.update([c(0, 100, 180), c(1, 200, 180)], now: 0.46)
    }
    check("a second finger landing 200 ms after the first is still a scroll", ["move (100,100)", "move (150,100)", "scroll 0,20", "scroll 0,20"]) { e in
        e.landingWindow = 0
        e.scrollSmoothing = 1
        e.update([c(0, 100, 100)], now: 0)
        e.tick(now: 0.2)                                   // before the hold delay
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0.2)
        e.update([c(0, 100, 120), c(1, 200, 120)], now: 0.22)
        e.update([c(0, 100, 140), c(1, 200, 140)], now: 0.24)
    }
    check("a scroll finger dropping out and back does not jump", ["move (150,100)", "scroll 0,20", "scroll 0,20"]) { e in
        e.landingWindow = 0
        e.scrollSmoothing = 1
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([c(0, 100, 120), c(1, 200, 120)], now: 0.02)
        e.update([c(0, 100, 140), c(1, 200, 140)], now: 0.04)  // scroll 0,20 x2 once past slop
        e.update([c(0, 100, 140)], now: 0.06)                   // finger 1 drops out
        e.update([c(0, 100, 140), c(1, 200, 260)], now: 0.08)   // and returns somewhere else
    }
    check("a glitch frame on a resting finger does not start a drag", ["move (100,100)", "down (100,100) x1", "up (100,100) x1"]) { e in
        e.landingWindow = 0
        e.update([c(0, 100, 100)], now: 0)
        e.update([c(0, 400, 100)], now: 0.02)  // glitch
        e.update([c(0, 101, 100)], now: 0.04)
        e.update([], now: 0.06)
    }
    check("a short drag becomes a scroll when a second finger lands late", ["move (100,300)", "down (100,300) x1", "drag (100,285)", "up (100,285) x1", "move (150,280)", "scroll 0,-20", "scroll 0,-20"]) { e in
        e.landingWindow = 0.12
        e.scrollSmoothing = 1
        e.update([c(0, 100, 300)], now: 0)
        e.update([c(0, 100, 285)], now: 0.13)  // past the landing window: drag starts
        e.update([c(0, 100, 280), c(1, 200, 280)], now: 0.25)  // second finger, 20 pt in
        e.update([c(0, 100, 260), c(1, 200, 260)], now: 0.40)
        e.update([c(0, 100, 240), c(1, 200, 240)], now: 0.42)
    }
    check("a finger dropping out mid-scroll keeps scrolling and still flings",
          ["move (150,100)", "scroll 0,20", "scroll 0,20", "scroll 0,20", "scroll 0,20", "fling 0,1000"]) { e in
        e.landingWindow = 0
        e.scrollSmoothing = 1
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([c(0, 100, 120), c(1, 200, 120)], now: 0.02)
        e.update([c(0, 100, 140)], now: 0.04)                  // finger 1 drops out; finger 0 keeps scrolling
        e.update([c(0, 100, 160), c(1, 200, 200)], now: 0.06)  // finger 1 back, further down: no jump
        e.update([c(0, 100, 180), c(1, 200, 220)], now: 0.08)
        e.update([], now: 0.09)
    }
    check("a lifting finger reported again after a scroll keeps the momentum", ["move (150,100)", "scroll 0,20", "scroll 0,20", "scroll 0,20", "fling 0,1000"]) { e in
        e.liftEcho = 0.08
        e.landingWindow = 0
        e.scrollSmoothing = 1
        e.update([c(0, 100, 100), c(1, 200, 100)], now: 0)
        e.update([c(0, 100, 120), c(1, 200, 120)], now: 0.02)
        e.update([c(0, 100, 140), c(1, 200, 140)], now: 0.04)
        e.update([c(0, 100, 160), c(1, 200, 160)], now: 0.06)
        e.update([], now: 0.07)
        e.update([c(1, 200, 165)], now: 0.10)  // echo of the lifting finger: no click, no cancel
        e.update([], now: 0.10)
    }
    check("one finger: moving scrolls", ["move (100,300)", "scroll 0,-10", "scroll 0,-20", "scroll 0,-20", "scroll 0,-20", "fling 0,-778"]) { e in
        e.oneFingerScroll = true; e.landingWindow = 0.06; e.scrollSmoothing = 1
        e.update([c(0, 100, 300)], now: 0)
        e.update([c(0, 100, 290)], now: 0.03)
        e.update([c(0, 100, 270)], now: 0.07)   // past the landing window: scroll from the touch point
        e.update([c(0, 100, 250)], now: 0.08)
        e.update([c(0, 100, 230)], now: 0.09)
        e.update([], now: 0.10)
    }
    check("one finger: touch and hold, then move, drags", ["move (100,300)", "down (100,300) x1", "drag (130,300)", "drag (160,300)", "up (160,300) x1"]) { e in
        e.oneFingerScroll = true; e.landingWindow = 0.06
        e.update([c(0, 100, 300)], now: 0)
        e.tick(now: 0.36)
        e.update([c(0, 130, 300)], now: 0.40)
        e.update([c(0, 160, 300)], now: 0.42)
        e.update([], now: 0.44)
    }
    check("one finger: a tap still clicks", ["move (100,300)", "down (100,300) x1", "up (100,300) x1"]) { e in
        e.oneFingerScroll = true; e.landingWindow = 0.06
        e.update([c(0, 100, 300)], now: 0)
        e.update([c(0, 101, 300)], now: 0.03)
        e.update([], now: 0.06)
    }
    check("one finger: a quick flick scrolls at once and flings", ["move (100,300)", "scroll 0,-30", "scroll 0,-30", "fling 0,-1500"]) { e in
        e.oneFingerScroll = true; e.landingWindow = 0.06
        e.update([c(0, 100, 300)], now: 0)
        e.update([c(0, 100, 270)], now: 0.02)
        e.update([c(0, 100, 240)], now: 0.04)
        e.update([], now: 0.05)
    }
    check("one finger: a second finger joining keeps scrolling without a jump", ["move (100,300)", "scroll 0,-20", "scroll 0,-20", "scroll 0,-20", "scroll 0,-20", "fling 0,-800"]) { e in
        e.oneFingerScroll = true; e.landingWindow = 0.06; e.scrollSmoothing = 1
        e.update([c(0, 100, 300)], now: 0)
        e.update([c(0, 100, 280)], now: 0.07)
        e.update([c(0, 100, 260)], now: 0.08)
        e.update([c(0, 100, 240), c(1, 200, 240)], now: 0.09)
        e.update([c(0, 100, 220), c(1, 200, 220)], now: 0.10)
        e.update([], now: 0.11)
    }
    check("one finger: another finger taking over does not jump", ["move (40,300)", "move (100,300)", "scroll 0,-30", "scroll 0,-20"]) { e in
        e.oneFingerScroll = true; e.landingWindow = 0.06; e.scrollSmoothing = 1
        e.update([c(0, 40, 300)], now: 0)       // a brief touch the panel then drops
        e.update([c(1, 100, 300)], now: 0.01)   // the real finger, 60 pt away
        e.update([c(1, 100, 270)], now: 0.07)
        e.update([c(1, 100, 250)], now: 0.08)
    }
    check("tap, then touch and move, drags at once", ["move (100,300)", "down (100,300) x1", "up (100,300) x1", "move (104,302)", "down (104,302) x1", "drag (120,302)", "drag (160,302)", "up (160,302) x1"]) { e in
        e.oneFingerScroll = true; e.landingWindow = 0.06
        e.update([c(0, 100, 300)], now: 0)
        e.update([], now: 0.05)                  // tap
        e.update([c(1, 104, 302)], now: 0.20)    // touch again at the same spot
        e.update([c(1, 120, 302)], now: 0.22)    // and move: drag, no waiting
        e.update([c(1, 160, 302)], now: 0.24)
        e.update([], now: 0.26)
    }
    check("tap, tap is still a double click", ["move (100,300)", "down (100,300) x1", "up (100,300) x1", "move (102,300)", "down (102,300) x2", "up (102,300) x2"]) { e in
        e.oneFingerScroll = true; e.landingWindow = 0.06
        e.update([c(0, 100, 300)], now: 0)
        e.update([], now: 0.05)
        e.update([c(1, 102, 300)], now: 0.20)
        e.update([], now: 0.25)
    }
    check("a move long after a tap still scrolls", ["move (100,300)", "down (100,300) x1", "up (100,300) x1", "move (100,300)", "scroll 0,-30"]) { e in
        e.oneFingerScroll = true; e.landingWindow = 0.06; e.scrollSmoothing = 1
        e.update([c(0, 100, 300)], now: 0)
        e.update([], now: 0.05)
        e.update([c(1, 100, 300)], now: 1.0)
        e.update([c(1, 100, 270)], now: 1.07)
        e.update([], now: 1.08)
    }
    check("a flick still speeding up flings at its speed at the lift", ["move (100,300)", "scroll 0,-15", "scroll 0,-15", "scroll 0,-20", "scroll 0,-25", "fling 0,-2250"]) { e in
        e.oneFingerScroll = true; e.landingWindow = 0; e.scrollSmoothing = 1; e.flingFitWindow = 0.03
        e.update([c(0, 100, 300)], now: 0)
        e.update([c(0, 100, 295)], now: 0.01)
        e.update([c(0, 100, 285)], now: 0.02)
        e.update([c(0, 100, 270)], now: 0.03)
        e.update([c(0, 100, 250)], now: 0.04)
        e.update([c(0, 100, 225)], now: 0.05)
        e.update([], now: 0.055)
    }
    check("one finger, then two, then three without moving fires no swipe", ["move (100,300)", "scroll 0,-10"]) { e in
        e.oneFingerScroll = true; e.landingWindow = 0.06; e.swipeDistance = 60; e.scrollSmoothing = 1
        e.update([c(0, 100, 300)], now: 0)
        e.update([c(0, 100, 290)], now: 0.01)                               // one-finger scroll starts
        e.update([c(0, 100, 290), c(1, 220, 290)], now: 0.02)              // second finger, 120 pt right
        e.update([c(0, 100, 290), c(1, 220, 290), c(2, 340, 290)], now: 0.03)  // third: now a three-finger touch
        e.update([c(0, 100, 290), c(1, 220, 290), c(2, 340, 290)], now: 0.05)
        e.update([], now: 0.5)
    }
    check("three-finger tap", ["gesture three-tap"]) { e in
        e.update([c(0, 100, 100), c(1, 150, 100), c(2, 200, 100)], now: 0)
        e.update([], now: 0.15)
    }
    check("three-finger swipe right fires once", ["gesture three-swipe-right"]) { e in
        e.update([c(0, 100, 100), c(1, 150, 100), c(2, 200, 100)], now: 0)
        e.update([c(0, 160, 102), c(1, 210, 102), c(2, 260, 102)], now: 0.05)
        e.update([c(0, 260, 104), c(1, 310, 104), c(2, 360, 104)], now: 0.10)
        e.update([c(0, 360, 104), c(1, 410, 104), c(2, 460, 104)], now: 0.15)
        e.update([c(1, 410, 104)], now: 0.20)
        e.update([], now: 0.25)
    }
    check("fingers landing one by one still make a four-finger swipe up", ["move (100,300)", "gesture four-swipe-up"]) { e in
        e.update([c(0, 100, 300)], now: 0)
        e.update([c(0, 100, 300), c(1, 150, 300), c(2, 200, 300)], now: 0.03)
        e.update([c(0, 100, 300), c(1, 150, 300), c(2, 200, 300), c(3, 250, 300)], now: 0.06)
        e.update([c(0, 100, 225), c(1, 150, 225), c(2, 200, 225), c(3, 250, 225)], now: 0.12)
        e.update([c(0, 100, 150), c(1, 150, 150), c(2, 200, 150), c(3, 250, 150)], now: 0.15)
        e.update([], now: 0.2)
    }
    check("swipe in from the left edge", ["move (5,400)", "gesture edge-left"]) { e in
        e.bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        e.update([c(0, 5, 400)], now: 0)
        e.update([c(0, 30, 401)], now: 0.03)
        e.tick(now: 0.2)  // still travelling inward: no press
        e.update([c(0, 80, 402)], now: 0.06)
        e.update([c(0, 200, 402)], now: 0.09)
        e.update([], now: 0.12)
    }
    check("a drag along the edge stays a drag", ["move (5,400)", "down (5,400) x1", "drag (8,500)", "up (8,500) x1"]) { e in
        e.bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        e.update([c(0, 5, 400)], now: 0)
        e.update([c(0, 8, 500)], now: 0.03)
        e.update([], now: 0.06)
    }
    check("a tap in the edge zone is still a click", ["move (995,400)", "down (995,400) x1", "up (995,400) x1"]) { e in
        e.bounds = CGRect(x: 0, y: 0, width: 1000, height: 800)
        e.update([c(0, 995, 400)], now: 0)
        e.update([], now: 0.05)
    }
    for (text, ok) in [("option+space", true), ("cmd+shift+tab", true), ("ctrl+f12", true), ("hyper+x", false), ("cmd+nokey", false)] {
        let parsed = (try? KeyCombo(text)) != nil
        print((parsed == ok ? "ok    " : "FAIL  ") + "key combination \"\(text)\" " + (ok ? "parses" : "is rejected"))
        if parsed != ok { failures += 1 }
    }

    let m = DisplayMapper(display: CGMainDisplayID(), rotationOverride: 0)
    let b = CGDisplayBounds(CGMainDisplayID())
    let centre = m.point(nx: 0.5, ny: 0.5), corner = m.point(nx: 1, ny: 1)
    let mapOK = abs(centre.x - b.midX) < 1 && abs(centre.y - b.midY) < 1 && b.contains(corner)
    print((mapOK ? "ok    " : "FAIL  ") + "panel centre maps to the display centre, far corner stays inside")
    if !mapOK { failures += 1 }

    print(failures == 0 ? "\nAll checks passed." : "\n\(failures) check(s) failed.")
    exit(failures == 0 ? 0 : 1)
}

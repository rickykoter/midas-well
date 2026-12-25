import Foundation

func gestures() -> Never {
    let initFile = flag("--init")
    let path = option("--config") ?? ConfigFile.defaultPath
    if initFile {
        if FileManager.default.fileExists(atPath: path) { fail("\(path) already exists; edit it, or delete it first.") }
        do {
            try ConfigFile.ensureExists(at: path)
        } catch { fail("Could not write \(path): \(error)") }
        print("Wrote \(path)")
    }
    let actions: GestureActions
    do { actions = try GestureActions(path: path) } catch { fail("\(error)") }
    print("Config: " + (actions.fileExists ? path : "none, using defaults (midas gestures --init writes \(path))"))
    print("Display: " + (actions.display ?? "the only external one"))
    print("Edge zone: \(actions.edgeMargin * 100)% of the display")
    print("Scroll scale: \(actions.scrollScale)")
    print("App switcher step: \(actions.switcherStep) points")
    print("Momentum: deceleration \(actions.momentumDeceleration) per ms, from \(actions.minFlingSpeed) points/s; smoothing \(actions.scrollSmoothing)")
    print("Landing window: \(Int(actions.landingWindow * 1000)) ms\n")
    for name in GestureActions.gestureNames {
        print(name.padding(toLength: 20, withPad: " ", startingAt: 0) + actions.describeGlobal(name))
    }
    let overrides = actions.appOverrides
    if !overrides.isEmpty {
        print("\nIn particular apps:")
        for o in overrides {
            print("  " + o.app.padding(toLength: 26, withPad: " ", startingAt: 0) + o.gesture.padding(toLength: 20, withPad: " ", startingAt: 0) + o.action)
        }
    }
    print("\nActions: a key combination (cmd, shift, option, ctrl, fn + a key), \"shell: <command>\", \"app-switcher\", \"call-window\", \"keyboard\", or \"none\".")
    exit(0)
}

import CoreGraphics
import Foundation

/// The engine settings that decide how touches are read. `run` takes them
/// from the config; the bench sweeps them.
/// Its defaults are the shipped ones, from `GestureActions` (the config).
/// `GestureEngine`'s own defaults are the plainer baseline the selftest uses.
struct EngineSettings: Equatable {
    var landingWindow: Double = 0.06
    var holdDelay: Double = 0.25
    var slop: CGFloat = 5
    var scrollSmoothing: CGFloat = 0.6
    var liftEcho: Double = 0
    var maxStep: CGFloat = 120
    var swipeDistance: CGFloat = 60
    var oneFingerScroll = true
    var flingFitWindow: Double = 0.03
    var flushOnLift = false
    /// 0: pinching off.
    var pinchDistance: CGFloat = 18
    /// 0: rotating off.
    var rotateDistance: CGFloat = 24
    /// 0: holding presses the button instead.
    var longPressRightClick: Double = 0.7

    init() {}

    init(actions a: GestureActions) {
        landingWindow = a.landingWindow
        holdDelay = a.holdDelay
        slop = a.slop
        scrollSmoothing = a.scrollSmoothing
        liftEcho = a.liftEcho
        maxStep = a.maxStep
        swipeDistance = a.swipeDistance
        oneFingerScroll = a.oneFingerScroll
        flingFitWindow = a.flingFitWindow
        flushOnLift = true
        pinchDistance = a.pinch == .none ? 0 : a.pinchDistance
        rotateDistance = a.rotate ? a.rotateDistance : 0
        longPressRightClick = a.longPressRightClick
    }

    func apply(to e: GestureEngine) {
        e.landingWindow = landingWindow
        // The press for a resting finger must not come before more fingers can land.
        e.holdDelay = max(holdDelay, landingWindow + 0.03)
        e.slop = slop
        e.scrollSmoothing = scrollSmoothing
        e.liftEcho = liftEcho
        e.maxStep = maxStep
        e.swipeDistance = swipeDistance
        e.oneFingerScroll = oneFingerScroll
        e.flingFitWindow = flingFitWindow
        e.flushOnLift = flushOnLift
        e.pinchDistance = pinchDistance
        e.rotateDistance = rotateDistance
        // The right click must come well after the hold that starts a drag.
        e.longPressRightClick = longPressRightClick > 0 ? max(longPressRightClick, e.holdDelay + 0.2) : 0
    }

    var json: String {
        String(format: "\"landingWindow\": %.2f, \"holdDelay\": %.2f, \"slop\": %.0f, \"scrollSmoothing\": %.2f, \"liftEcho\": %.2f, \"maxStep\": %.0f, \"swipeDistance\": %.0f, \"oneFingerScroll\": %@, \"flingFitWindow\": %.3f",
               landingWindow, holdDelay, slop, scrollSmoothing, liftEcho, maxStep, swipeDistance, oneFingerScroll ? "true" : "false",
               flingFitWindow)
    }
}

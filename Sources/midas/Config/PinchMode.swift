/// How a pinch zooms.
enum PinchMode: String {
    /// Magnify gesture events: smooth zoom where apps support it.
    case magnify
    /// cmd+= and cmd+- in steps: works in most apps that zoom.
    case keys
    /// Two fingers only scroll.
    case none
}

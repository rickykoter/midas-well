import Foundation

/// The privacy permissions `run` needs.
enum Permission: String {
    case accessibility = "Accessibility"
    case inputMonitoring = "Input Monitoring"

    /// Its page in System Settings > Privacy & Security.
    var settings: URL {
        let page = self == .accessibility ? "Privacy_Accessibility" : "Privacy_ListenEvent"
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)")!
    }
}

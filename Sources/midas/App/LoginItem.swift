import Foundation

/// A per-user LaunchAgent that runs `midas run --wait` at login and starts
/// it again if it exits. It runs a copy of the binary, so rebuilding the repo
/// does not change what is running (or its privacy permissions) until the
/// next `install`.
enum LoginItem {
    static let label = "local.midas"
    static var plistPath: String { (NSHomeDirectory() as NSString).appendingPathComponent("Library/LaunchAgents/\(label).plist") }
    static var binaryPath: String { (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/midas/midas") }
    static var logPath: String { (NSHomeDirectory() as NSString).appendingPathComponent("Library/Logs/midas.log") }
    private static var domain: String { "gui/\(getuid())" }

    @discardableResult
    private static func launchctl(_ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = args
        p.standardError = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    static func install(extraArgs: [String]) throws {
        let fm = FileManager.default
        // The running binary, wherever it was started from (argv[0] can be a
        // bare name found on PATH).
        guard let me = Bundle.main.executableURL?.resolvingSymlinksInPath().path else {
            throw ConfigError(description: "cannot tell where this binary is")
        }
        let target = URL(fileURLWithPath: binaryPath).resolvingSymlinksInPath().path
        launchctl(["bootout", "\(domain)/\(label)"])  // an older copy, if any
        try fm.createDirectory(atPath: (binaryPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try fm.createDirectory(atPath: (plistPath as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if me != target {  // run from the installed copy: keep it
            if fm.fileExists(atPath: binaryPath) { try fm.removeItem(atPath: binaryPath) }
            try fm.copyItem(atPath: me, toPath: binaryPath)
        }
        // launchd starts it in /, so file options need absolute paths.
        var extraArgs = extraArgs
        for (i, a) in extraArgs.enumerated() where ["--config", "--record"].contains(a) && i + 1 < extraArgs.count {
            extraArgs[i + 1] = URL(fileURLWithPath: extraArgs[i + 1]).standardizedFileURL.path
        }
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": [binaryPath, "run", "--wait"] + extraArgs,
            "RunAtLoad": true,
            // Start again after a crash, or to pick up a new permission.
            "KeepAlive": ["SuccessfulExit": false],
            "ThrottleInterval": 10,
            "ProcessType": "Interactive",
            "StandardOutPath": logPath,
            "StandardErrorPath": logPath,
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: URL(fileURLWithPath: plistPath))
        let status = launchctl(["bootstrap", domain, plistPath])
        if status != 0 { throw ConfigError(description: "launchctl bootstrap failed (\(status)); see \(plistPath)") }
    }

    static func uninstall() throws {
        launchctl(["bootout", "\(domain)/\(label)"])
        let fm = FileManager.default
        for p in [plistPath, binaryPath] where fm.fileExists(atPath: p) { try fm.removeItem(atPath: p) }
    }
}

/// Exit status of `run --wait` when it should be started again later (macOS
/// applies a new Input Monitoring grant only to a new process). launchd restarts it after ThrottleInterval.
let exitRetryLater: Int32 = 75

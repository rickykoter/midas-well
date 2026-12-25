import Darwin
import Foundation

/// Runs a gesture's shell command.
///
/// macOS normally lets a child process use its parent's privacy permissions,
/// so a command started from here would get midas's Accessibility and Input
/// Monitoring: enough to type into any app and read the keyboard. The child is
/// started "disclaimed" instead, which makes it answer for its own
/// permissions. The call is private (Chromium and LLDB use it too); if it is
/// missing, the command does not run.
enum Shell {
    private typealias DisclaimFn = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32

    @discardableResult
    static func run(_ command: String) throws -> pid_t {
        let all = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
        guard let symbol = dlsym(all, "responsibility_spawnattrs_setdisclaim") else {
            throw ConfigError(description: "this macOS cannot start a command without midas's permissions")
        }
        let disclaim = unsafeBitCast(symbol, to: DisclaimFn.self)

        func check(_ status: Int32) throws {
            if status != 0 { throw ConfigError(description: String(cString: strerror(status))) }
        }
        var attributes: posix_spawnattr_t?
        try check(posix_spawnattr_init(&attributes))
        defer { posix_spawnattr_destroy(&attributes) }
        try check(disclaim(&attributes, 1))
        // `run` ignores these two signals; the command should not.
        var defaults = sigset_t()
        sigemptyset(&defaults)
        sigaddset(&defaults, SIGINT)
        sigaddset(&defaults, SIGTERM)
        try check(posix_spawnattr_setsigdefault(&attributes, &defaults))
        try check(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_CLOEXEC_DEFAULT)))

        var files: posix_spawn_file_actions_t?
        try check(posix_spawn_file_actions_init(&files))
        defer { posix_spawn_file_actions_destroy(&files) }
        try check(posix_spawn_file_actions_addopen(&files, 0, "/dev/null", O_RDONLY, 0))
        try check(posix_spawn_file_actions_addinherit_np(&files, 1))
        try check(posix_spawn_file_actions_addinherit_np(&files, 2))

        let words: [String] = ["/bin/sh", "-c", command]
        var argv: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) }
        argv.append(nil)
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        try check(posix_spawn(&pid, "/bin/sh", &files, &attributes, &argv, environ))
        // Collect it when it ends, so it does not stay behind as a zombie.
        let child = pid
        DispatchQueue.global(qos: .utility).async {
            var status: Int32 = 0
            while waitpid(child, &status, 0) == -1 && errno == EINTR {}
        }
        return pid
    }
}

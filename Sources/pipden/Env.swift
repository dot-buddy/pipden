import Foundation

/// Opening the app from inside a tab (open, update.sh) brings that tab's environment into the app and spreads it to every tab.
/// main.swift already removed CLAUDE* and CMUX_*, but the rest (AI_AGENT, GIT_EDITOR, the update marker…) leaked in the 2026-12-15 update. Reset to what a launch from the Dock gives.
enum Env {
    /// Settings of a test run (PIPDEN_BACKGROUND, PIPDEN_HOME, PIPDEN_PASTEBOARD). Builds we hand out (PIPDEN_RELEASE=1 in build.sh) ignore them and have no debug command:
    /// otherwise any program could start a hidden copy and use the permissions given to pipden.
    static func test(_ name: String) -> String? {
        #if TESTING
        return ProcessInfo.processInfo.environment[name]
        #else
        return nil
        #endif
    }
    static let isTest = test("PIPDEN_BACKGROUND") != nil
    static let testNames = ["PIPDEN_BACKGROUND", "PIPDEN_HOME", "PIPDEN_PASTEBOARD", "PIPDEN_UPDATE_BASE", "PIPDEN_UPDATE_KEY", "PIPDEN_UPDATE_QUIET"]

    static func clean() {
        let env = ProcessInfo.processInfo.environment
        guard env["PIPDEN_TAB_ID"] != nil || env["CLAUDECODE"] != nil || env["CMUX_SURFACE_ID"] != nil else { return }
        let keep: Set = ["HOME", "USER", "LOGNAME", "SHELL", "TMPDIR", "LANG", "SSH_AUTH_SOCK", "SECURITYSESSIONID", "COMMAND_MODE", "__CF_USER_TEXT_ENCODING",
                         "__CFBundleIdentifier", "LaunchInstanceID", "OSLogRateLimit"]
        for key in env.keys where !keep.contains(key) && !testNames.contains(key) && !key.hasPrefix("XPC_") { unsetenv(key) }
        setenv("PATH", "/usr/bin:/bin:/usr/sbin:/sbin", 1)
    }
}

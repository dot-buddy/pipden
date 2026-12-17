import AppKit

Env.clean()

// When launched from another terminal, remove its values so they do not leak into new shells.
for key in ProcessInfo.processInfo.environment.keys
where key.hasPrefix("CMUX_") || key.hasPrefix("CLAUDE") && key != "CLAUDE_CONFIG_DIR" || key.hasPrefix("GHOSTTY_") || key == "TERM_PROGRAM" || key == "TERMINFO" {
    unsetenv(key)
}

MainActor.assumeIsolated {
    let delegate = AppDelegate()
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    app.run()
}

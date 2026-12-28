import AppKit

/// Keeps the app up to date. Looks once a day (only if the user agreed), gets a new version ready in the background and swaps it in when that interrupts nothing:
/// every session idle, no program running in a shell, nobody at the Mac. Or when the app quits anyway.
@MainActor
final class Updater {
    private let state: AppState, notifier: Notifier
    /// What a restart now would interrupt.
    var note: () -> String = { "" }
    /// Quits without asking.
    var quit: () -> Void = {}

    private(set) var ready: (version: String, app: URL)? { didSet { tellNews() } }
    /// The version to show in the window. nil once there is nothing to install, or the user chose Later: it is installed on quit and stays in the menu.
    var onNews: (String?) -> Void = { _ in }
    private var news: String?, later = false
    private func tellNews() {
        let now = later || !(asked || state.autoUpdate == true) ? nil : ready?.version
        if now != news { (news, _) = (now, onNews(now)) }
    }
    /// The user asked for the version that is ready. One that came by itself is dropped when the setting is turned off.
    private var asked = false
    private var working = false, relaunch = false, calmSince: Date?, readySince = Date(), reminded = false
    private var lastCheck = Date.distantPast
    private var timer: Timer?
    /// A version that did not start and was taken back. Not installed again on its own.
    private static let failed = Files.dir.appendingPathComponent("update-failed")
    /// How long things must be quiet, and nobody at the keyboard.
    private let quiet = Env.test("PIPDEN_UPDATE_QUIET").flatMap(Double.init) ?? 300

    init(state: AppState, notifier: Notifier) { (self.state, self.notifier) = (state, notifier) }

    func start() {
        guard Release.isOurs else { return }
        // What an earlier update left behind: the previous version, kept until this one has proved to run.
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            let left = Release.staging(Bundle.main.bundleURL)
            if self?.ready == nil, self?.working == false, FileManager.default.fileExists(atPath: left.path) { try? FileManager.default.removeItem(at: left) }
        }
        if state.autoUpdate == nil, !Env.isTest { askOnce() }
        timer = Timer.scheduledTimer(withTimeInterval: Env.isTest ? 1 : 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }

    private func askOnce() {
        let a = NSAlert()
        a.messageText = L("Keep pipden up to date?")
        a.informativeText = L("pipden can look for a new version on GitHub once a day and install it while every session is idle and you are away. Tabs, unsent prompts and Claude conversations come back. Only the app's version is sent. You can change this in Settings.")
        a.addButton(withTitle: L("Update Automatically"))
        a.addButton(withTitle: L("Not Now"))
        a.ask { [weak self] in self?.state.autoUpdate = $0 == .alertFirstButtonReturn }
    }

    private func tick() {
        dropIfOld()
        tellNews()   // the setting may have changed
        guard state.autoUpdate == true else { return calmSince = nil }
        guard let ready else {
            // Wait a minute after launch: the network may not be up yet.
            if !working, Date().timeIntervalSince(lastCheck) > 86400, ProcessInfo.processInfo.systemUptime - launched > (Env.isTest ? 1 : 60) { check(asked: false) }
            return
        }
        if isCalm { calmSince = calmSince ?? Date() } else { calmSince = nil }
        if let calmSince, Date().timeIntervalSince(calmSince) >= min(quiet, 60) { return restart() }
        if !reminded, Date().timeIntervalSince(readySince) > 2 * 86400 {
            reminded = true
            notifier.post(title: L("pipden \(ready.version) is ready"), body: L("It is installed when you quit pipden, or from the pipden menu."))
        }
    }

    private let launched = ProcessInfo.processInfo.systemUptime

    /// Nothing is lost by restarting now. Text typed at a shell prompt would be, hence the wait for nobody at the keyboard.
    private var isCalm: Bool {
        state.allTabs.allSatisfy(\.canRestart) && state.workspaces.allSatisfy { $0.subagents == 0 && $0.shells == 0 }
            && NSApp.modalWindow == nil && NSApp.windows.allSatisfy { $0.attachedSheet == nil }
            && (Env.isTest || CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!) >= quiet)
    }

    // MARK: Looking for a version

    var menuTitle: String { ready.map { L("Update to \($0.version)…") } ?? L("Check for Updates…") }

    /// From the menu.
    func checkNow() { dropIfOld(); if ready != nil { Task { await offer() } } else { check(asked: true) } }

    /// A version made ready before the app on disk was replaced by a newer one would take it back to the older one.
    private func dropIfOld() {
        guard let ready, !Release.isNewer(ready.version, than: Release.installed) else { return }
        NSLog("pipden: dropping %@, %@ is installed", ready.version, Release.installed)
        try? FileManager.default.removeItem(at: ready.app)
        self.ready = nil
    }

    /// `asked`: the user chose it, so say what happened.
    func check(asked: Bool) {
        guard !working else { return }
        (working, lastCheck) = (true, Date())
        Task {
            defer { working = false }
            do {
                let r = try await Release.latest()
                guard Release.isNewer(r.version, than: Release.installed) else {
                    if asked { await say(L("pipden is up to date"), L("You have \(Release.installed), the latest version.")) }
                    return
                }
                guard Release.isOurs else {
                    if asked, await say(L("pipden \(r.version) is available"), L("This copy was built from source, so it does not replace itself."), L("Open Release Page"), L("Cancel")) { NSWorkspace.shared.open(r.page) }
                    return
                }
                if !asked, (try? String(contentsOf: Self.failed, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) == r.version { return }
                let app = try await Task.detached { try await r.stage() }.value
                (self.asked, later, readySince, reminded) = (asked, false, Date(), false)
                ready = (r.version, app)
                NSLog("pipden: %@ is ready to install", r.version)
                if asked { await offer() }
            } catch {
                NSLog("pipden: update %@", "\(error)")
                if asked { await say(L("The update did not work"), error.localizedDescription) }
            }
        }
    }

    private func offer() async {
        guard let ready else { return }
        asked = true
        if await say(L("pipden \(ready.version) is ready"), note() + "\n" + L("If you choose Later, it is installed when you quit pipden."), L("Restart Now"), L("Later")) { return restart() }
        later = true
        tellNews()
    }

    @discardableResult
    private func say(_ title: String, _ text: String, _ yes: String = L("OK"), _ no: String? = nil) async -> Bool {
        log.append(title + ": " + text)
        guard !Env.isTest || dialogs else { return false }
        let a = NSAlert()
        (a.messageText, a.informativeText) = (title, text)
        a.addButton(withTitle: yes)
        if let no { a.addButton(withTitle: no) }
        if !Env.isTest { NSApp.activate() }
        return await withCheckedContinuation { c in a.ask { c.resume(returning: $0 == .alertFirstButtonReturn) } }
    }
    /// What was shown, or in a test run would have been. `dialogs`: show them there too.
    private(set) var log: [String] = []
    var dialogs = false

    // MARK: Installing

    func restart() {
        guard ready != nil, !state.quitting else { return }
        relaunch = true
        Drafts.save(state.allTabs)
        FileManager.default.createFile(atPath: AppState.updatedMark.path, contents: nil)
        quit()
    }

    /// The last thing the app does. Also installs on an ordinary quit, without opening again.
    func finish() {
        dropIfOld()
        guard let ready, relaunch || asked || state.autoUpdate == true, FileManager.default.fileExists(atPath: ready.app.path), Release.swap(ready.app) else {
            if relaunch { open(nil) }
            return
        }
        if relaunch { open(ready) }
    }

    /// A small shell script outlives us: it opens the app and, if that one does not answer within a minute, puts the previous version back.
    private func open(_ new: (version: String, app: URL)?) {
        let script = """
        pid=$1 app=$2 old=$3 version=$4 failed=$5; shift 5
        pids() { /bin/ps -axo pid=,comm= | while read -r p c; do [ "$c" != "$app/Contents/MacOS/pipden" ] || echo "$p"; done; }
        i=0; while /bin/kill -0 "$pid" 2>/dev/null && [ $i -lt 120 ]; do /bin/sleep 0.5; i=$((i+1)); done
        /usr/bin/open "$@" "$app"
        i=0; while [ $i -lt 60 ]; do /bin/sleep 1; "$app/Contents/Helpers/pipden" ping >/dev/null 2>&1 && exit 0; i=$((i+1)); [ $i -lt 15 ] || [ -n "$(pids)" ] || break; done
        [ -n "$version" ] && [ -d "$old" ] || exit 1
        for s in TERM KILL; do for p in $(pids); do /bin/kill -$s "$p"; /bin/sleep 3; done; done
        /bin/mv "$app" "$old.bad" && /bin/mv "$old" "$app" && /usr/bin/open "$@" "$app"
        printf %s "$version" >"$failed"
        /bin/rm -rf "$old.bad"
        """
        let p = Process(), app = Bundle.main.bundleURL
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", script, "pipden-update", "\(getpid())", app.path, Release.staging(app).path, new?.version ?? "", Self.failed.path] + Self.openOptions
        p.environment = ProcessInfo.processInfo.environment.merging(["PIPDEN_SOCKET": Files.socket.path]) { $1 }
        (p.standardInput, p.standardOutput, p.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice, FileHandle.nullDevice)
        do { try p.run() } catch { NSLog("pipden: reopening %@", "\(error)") }
    }

    /// A test run opens the same way it was opened.
    private static var openOptions: [String] {
        guard Env.isTest else { return [] }
        return ["-g", "-n"] + Env.testNames.compactMap { k in Env.test(k).map { ["--env", "\(k)=\($0)"] } }.joined()
    }
}

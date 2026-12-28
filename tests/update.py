#!/usr/bin/env python3
"""Lets the app update itself from a stand-in for GitHub: refuses a bad signature, waits for running programs but not for caffeinate, which starts again, swaps, goes back from a version that does not work,
never puts back an older version than one installed meanwhile.

  python3 -I tests/update.py dist/pipden.app
"""
import http.server, json, os, plistlib, shutil, sys, threading

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from app import App, Checks, SESSION, run

SIGN = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "scripts/sign-update.swift")
latest = "0.0.1"


class GitHub(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        if self.path == "/releases/latest":
            self.send_response(302)
            self.send_header("Location", "/releases/tag/v" + latest)
            return self.end_headers()
        name = {n: n for n in os.listdir(releases)}.get(os.path.basename(self.path))   # only what is in the folder
        data = b"page" if "/tag/" in self.path else open(f"{releases}/{name}", "rb").read() if name else None
        self.send_response(404 if data is None else 200)
        self.send_header("Content-Length", str(len(data or b"")))
        self.end_headers()
        if self.command == "GET" and data:
            self.wfile.write(data)


def stamp(bundle, version):
    """Another version number, and permission to talk to 127.0.0.1 without https. Signed again ad-hoc."""
    path = bundle + "/Contents/Info.plist"
    with open(path, "rb") as f:
        info = plistlib.load(f)
    info |= {"CFBundleShortVersionString": version, "NSAppTransportSecurity": {"NSAllowsLocalNetworking": True}}
    with open(path, "wb") as f:
        plistlib.dump(info, f)
    r = run("codesign", "--force", "--sign", "-", bundle)
    assert r.returncode == 0, r.stderr


def release(version, program=None, signed=True):
    """program: what to put in place of the app, as C."""
    global latest
    bundle = releases + "/x/pipden.app"
    shutil.rmtree(releases + "/x", ignore_errors=True)
    run("ditto", sys.argv[1], bundle)
    if program:
        App.write(releases + "/x.c", program)
        assert run("cc", "-o", bundle + "/Contents/MacOS/pipden", releases + "/x.c").returncode == 0
    stamp(bundle, version)
    archive = f"{releases}/pipden-{version}.zip"
    run("ditto", "-c", "-k", "--keepParent", bundle, archive)
    sign = lambda key: run("swift", SIGN, archive, env=dict(os.environ, UPDATE_SIGNING_KEY=key)).stdout
    App.write(archive + ".sig2", sign(private if signed else old_private))   # not signed: with the key of versions before 0.1.3
    App.write(archive + ".sig", sign(old_private))
    latest = version


check = Checks()
private, public = run("swift", SIGN, "--new-key").stdout.split()
old_private, old_public = run("swift", SIGN, "--new-key").stdout.split()
server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), GitHub)
threading.Thread(target=server.serve_forever, daemon=True).start()
with App(sys.argv[1]) as app:
    releases = app.dir + "/releases"
    os.makedirs(releases)
    stamp(app.app, "0.0.1")
    app.extra = dict(PIPDEN_UPDATE_BASE=f"http://127.0.0.1:{server.server_port}", PIPDEN_UPDATE_KEY=public, PIPDEN_UPDATE_QUIET="3")
    now = lambda: app.debug("update")
    programs = lambda: str(app.debug("programs").get("list"))
    ref = lambda name: next((w["ref"] for w in json.loads(app("tree", "--json"))["all"] if w["title"] == name), "")
    close = lambda name: app("close-workspace", "--workspace", ref(name))
    app.start()
    app("new-workspace", "--name", "keep me")

    release("0.0.2", signed=False)
    app.debug("update", check=True)
    check("a bad signature is refused", app.until(lambda: "signature" in str(now().get("log"))) and now()["ready"] == "", now())

    release("0.0.2")
    App.write(app.home + "/deploy.sh", "#!/bin/bash\nwhile read -r -t 1 _ || true; do :; done\n", 0o755)
    app("new-workspace", "--name", "script", "--command", f"'{app.home}/deploy.sh'")
    app("new-workspace", "--name", "job", "--command", "sleep 600 &")
    app("new-workspace", "--name", "chat", "--command", app.fake_claude(app.home + "/claude", "idle"))
    app("new-workspace", "--name", "awake", "--command", "caffeinate -i -t 600")
    app("new-workspace", "--name", "left over", "--command", "(caffeinate -i -t 120 &)")   # like one a Claude leaves behind: not started at the prompt
    again = lambda: app.debug("programs").get("again") or []
    check("programs at work are seen", app.until(lambda: "deploy.sh" in programs() and "sleep" in programs() and "<idle>" in app("tree")), (programs(), app("tree")))
    check("caffeinate started at the prompt is a program that comes back, one left behind is nothing", app.until(lambda: programs().count("'caffeinate'") == 1 and again() == ["caffeinate -i -t 600"]), (programs(), again()))
    app.debug("resume", on=False)
    before = app.pids()
    app.debug("update", auto=True, check=True, asked=False)
    check("a good one is ready", app.until(lambda: now().get("ready") == "0.0.2", 60), now())
    check("the character says so", "0.0.2" in now().get("bubble", ""), now())
    check("it waits for a script and a background job", not app.until(lambda: app.pids() != before, 10))
    close("script")
    check("it waits for a background job", not app.until(lambda: app.pids() != before, 10), programs())
    close("job")
    check("then it swaps", app.until(lambda: app.pids() and app.pids() != before, 60), (programs(), app("tree")))
    app.wait_up()
    check("nothing is left to say", now().get("bubble") == "", now())
    check("the new version runs with the old tabs", now().get("current") == "0.0.2" and "keep me" in app("list"), (now(), app("list")))
    chat = lambda: app.screen("--workspace", ref("chat")).replace("\n", "")
    check("a conversation comes back, whatever the setting says", app.until(lambda: "claude was called" in chat() and SESSION in chat()), chat())
    check("caffeinate did not hold the update back, and runs again", app.until(lambda: again() == ["caffeinate -i -t 600"]), (programs(), again()))

    for version, program, what in [("0.0.3", "int main(void) { return 1; }", "does not start"), ("0.0.4", "#include <unistd.h>\nint main(void) { for (;;) pause(); }", "starts but does not answer")]:
        if os.path.exists(app.state + "/update-failed"):
            os.remove(app.state + "/update-failed")
        release(version, program)
        app.debug("update", auto=True, check=True, asked=False)
        check(f"a version that {what} is taken back", app.until(lambda: os.path.exists(app.state + "/update-failed"), 150))
        app.wait_up()
        check("the previous one runs again", now().get("current") == "0.0.2" and "keep me" in app("list"), (now(), app("list")))

    release("0.0.5")
    app("new-workspace", "--name", "busy", "--command", "sleep 600")
    app.until(lambda: "sleep" in programs())
    app.debug("update", auto=True, check=True, asked=False)
    app.until(lambda: now().get("ready") == "0.0.5", 60)
    app.debug("update", auto=False)
    app.stop()
    app.start()
    check("turning the setting off drops a version that came by itself", now().get("current") == "0.0.2", now())

    app("new-workspace", "--name", "busy again", "--command", "sleep 600")
    app.until(lambda: "sleep" in programs())
    app.debug("update", auto=True, check=True, asked=False)
    check("the bubble names the version", app.until(lambda: "0.0.5" in now().get("bubble", ""), 60), now())
    app.debug("update", press=True)
    check("a click on it asks, and after Later it is gone", app.until(lambda: now().get("bubble") == "" and "0.0.5 is ready" in str(now().get("log")), 5), now())
    app.debug("update", auto=False)
    app.stop()
    app.start()
    check("a version the user asked for is installed on an ordinary quit", now().get("current") == "0.0.5", now())

    # brew or the one-line installer replaces the app while it runs, after an older version was made ready.
    release("0.0.6")
    app.debug("update", check=True, asked=False)
    app.until(lambda: now().get("ready") == "0.0.6", 60)
    stamp(app.app, "0.0.7")
    check("a version older than the one installed meanwhile is dropped", app.until(lambda: now().get("ready") == "" and now().get("menu") == "Check for Updates…", 10), now())
    app.stop()
    app.start()
    check("and quitting does not put it back", now().get("current") == "0.0.7", now())

    app.debug("update", check=True, dialogs=True)
    check("a dialog opens", app.until(lambda: app.debug("modal").get("open")))
    app("send", "--", "echo still $((40+2))\\n")
    check("terminals and commands go on behind it", app.until(lambda: "still 42" in app.screen(), 5), app.screen())
    app.debug("modal", text="OK")
check.end()

#!/usr/bin/env python3
"""Launches the built app in the background and uses it: terminal, tabs, shortcuts, links, control from outside, Claude sessions, restart.

  python3 -I tests/smoke.py dist/pipden.app [screenshot.png]
"""
import json, os, re, sys, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from app import App, Checks, SESSION, run

check = Checks()
with App(sys.argv[1]) as app:
    app.start()
    app("send", "--", "echo sum $((40+2))\\n")
    check("a command runs", app.until(lambda: "sum 42" in app.screen()), app.screen())

    app("new-workspace", "--name", "second", "--cwd", "/usr")
    app("new-tab", "--workspace", "2", "--name", "logs", "--cwd", "/var")
    check("workspaces and tabs", all(s in app("list") for s in ("second", "logs", "surface:3")), app("list"))
    check("a tab starts in its folder", app.until(lambda: app("send", "--surface", "surface:2", "--", "pwd\\n") and re.search(r"^/usr$", app.screen("--surface", "surface:2"), re.M)), app.screen("--surface", "surface:2"))

    # Shortcuts follow the letter printed on the key. Korean has no Latin letters, so there the position counts.
    for who, key, want in [("US", dict(key="t", code=17), "New Tab"), ("French A/Q", dict(key="w", code=6), "Close Tab"), ("Dvorak", dict(key="t", code=40), "New Tab"), ("Korean", dict(code=17), "New Tab")]:
        got = app.debug("shortcut", text="cmd", **key)
        check(f"shortcut, {who}", got.get("title") == want, got)

    app.write(app.home + "/a.txt", "hi")
    os.mkdir(app.home + "/code-1")
    for text, want in [("code-1/ \uc5d0 \uc788\uc5b4\uc694.", f"file://{app.home}/code-1/"), ("code-1/\uc5d0", f"file://{app.home}/code-1/"), ("code-1/\uc5c6\ub2e4", ""), ("https://example.com/x", "https://example.com/x"), ("a.txt:12", f"file://{app.home}/a.txt"), ("missing.txt", ""),
                       ("https://example.com/3|\uc548\ub0b4", "https://example.com/3"), ("https://example.com/3|the", "https://example.com/3"), ("https://example.com/3?a=1|\uc548\ub0b4", "https://example.com/3?a=1"),
                       ("https://example.com/css?family=A|B", "https://example.com/css?family=A%7CB")]:
        got = app.debug("link", text=text, base=app.home)
        check(f"link {text}", got.get("url", "?").replace("file:///private", "file://") == want.replace("file:///private", "file://"), got)

    # A path in a sentence: what the mouse finds there, and Finder with the option key or from the right-click menu.
    def find(line, **k):
        app("send", "--", f"clear; printf '\\n\\n%s\\n' '{line}'\\n")
        app.until(lambda: app.screen().strip().startswith(line[:8]))
        for y in range(12, 120, 8):
            got = app.debug("linkClick", at=[60, y], **k)
            if got.get("opened") or got.get("revealed"):
                return got, y
        return got, 0
    folder = app.home + "/code-1/"
    same = lambda a, b: [x.replace("/private/", "/").rstrip("/") for x in a] == [x.replace("/private/", "/").rstrip("/") for x in b]
    got, y = find(folder + " \uc5d0 \uc788\uc5b4\uc694.")
    check("a folder in a Korean sentence opens", same(got.get("opened", []), [folder]), got)
    app.debug("linkClick", at=[60, y], hover=True)
    check("only the folder is the link", app.debug("pointing").get("text", "").strip() == folder, app.debug("pointing"))
    got, y = find(app.home + "/a.txt")
    check("a file opens", same(got.get("opened", []), [app.home + "/a.txt"]), got)
    got, y = find(app.home + "/a.txt", option=True)
    check("with the option key it is shown in Finder", same(got.get("revealed", []), [app.home + "/a.txt"]) and not got.get("opened"), got)
    got = app.debug("linkClick", at=[60, y], menu="Show in Finder")
    check("the right-click menu shows it in Finder", same(got.get("revealed", []), [app.home + "/a.txt"]), got)
    got = app.debug("linkClick", at=[60, 400], menu="Show in Finder")
    check("but not where there is no file", got.get("items") == ["Copy", "Paste"], got)

    app.debug("board", set="echo one\necho two\n")
    app.debug("drop")
    check("several dropped lines are not run without asking", app.until(lambda: app.debug("sheet").get("open")) and "one" not in app.screen(), app.screen())
    app.debug("sheet", text="Cancel")

    # A full-screen program that is killed leaves mouse reports, key codes and its page behind. The mouse must not type into the shell then.
    app.write(app.dir + "/tui.py", '''import os, signal, sys, termios, tty, select
tty.setcbreak(0)
sys.stdout.write("\\x1b[?1049h\\x1b[2J\\x1b[?1003h\\x1b[?1006h\\x1b[?1004h\\x1b[>1ufull screen\\r\\n"); sys.stdout.flush()
got = b""
while b"q" not in got:
    got += os.read(0, 1000)
    if b"M" in got: sys.stdout.write("mouse seen\\r\\n"); sys.stdout.flush()
os.kill(os.getpid(), signal.SIGKILL)
''')
    app("send", "--", f"clear; echo before; '{sys.executable}' {app.dir}/tui.py\\n")
    app.until(lambda: "full screen" in app.screen())
    app.debug("move")
    check("a full-screen program gets the mouse", app.until(lambda: "mouse seen" in app.screen()), app.screen())
    app("send", "--", "q")
    check("it is killed", app.until(lambda: "illed" in app.screen() or "KILL" in app.screen()), app.screen())
    app.debug("move")
    time.sleep(1)
    app.debug("move")
    app("send", "--", "echo clean $((40+3))\\n")
    check("after that the mouse types nothing and the shell's page is back", app.until(lambda: "clean 43" in app.screen(), 5) and not re.search(r"\d+;\d+M|full screen", app.screen()) and "before" in app.screen(), app.screen())

    # Only programs started in a tab may control the app, unless the user allows more.
    app.debug("outside", on=False)
    check("outside is refused", "did not come from a pipden tab" in app("list"), app("list"))
    app.debug("insert", text=f"pipden list > '{app.dir}/inside.txt' 2>&1")
    app.debug("key", code=36, text="\r")
    inside = lambda: os.path.exists(app.dir + "/inside.txt") and open(app.dir + "/inside.txt").read()
    check("a tab is allowed", app.until(lambda: "second" in (inside() or "")), inside())
    app.debug("outside", on=True)

    # A Claude with its own CLAUDE_CONFIG_DIR is found, and resumed with it after a restart.
    other = app.home + "/claude two"
    app("send", "--surface", "surface:3", "--", app.fake_claude(other, "busy") + "\\n")
    check("a Claude session is seen", app.until(lambda: "<running>" in app("tree"), 30), app("tree"))
    if len(sys.argv) > 2:
        run("screencapture", "-x", "-o", "-l", str(app.debug("info").get("window")), sys.argv[2])

    time.sleep(1)
    app.stop()
    app.start()
    check("names come back", "second" in app("list") and "logs" in app("list"), app("list"))
    tabs = [s for w in json.loads(app("tree", "--json"))["all"] for p in w["panes"] for s in p["surfaces"]]
    logs = next((s["ref"] for s in tabs if s["title"] == "logs"), "surface:1")
    want = f"claude was called: dir={other} args=--resume {SESSION}"
    check("the conversation is resumed", app.until(lambda: want in app.screen("--surface", logs).replace("\n", "")), app.screen("--surface", logs))

    # A prompt kept by an update waits until its conversation shows an empty box.
    app.stop()
    with open(app.state + "/state.json") as f:
        tab = re.search(r'"id"\s*:\s*"([0-9A-F-]{36})"', next(t for t in re.findall(r"\{[^{}]*(?:\{[^{}]*\}[^{}]*)*\}", f.read()) if '"logs"' in t and SESSION in t)).group(1)
    kept = app.state + "/drafts-update.json"
    app.write(kept, json.dumps([dict(tab=tab, session=SESSION, text="half a thought")]))
    app.start()
    app.until(lambda: "claude was called" in app.screen("--surface", logs))
    time.sleep(4)
    check("an unsent prompt is kept while its Claude is not back", os.path.exists(kept) and "half a thought" not in app.screen("--surface", logs))
    app("send", "--surface", logs, "--", app.fake_claude(app.home + "/claude three", "idle") + "\\n")
    check("then it is typed back", app.until(lambda: "half a thought" in app.screen("--surface", logs) and not os.path.exists(kept), 30), app.screen("--surface", logs))

    # A list longer than the window follows the selection.
    app.debug("resize", w=700, h=300)
    for n in range(12):
        app("new-workspace", "--name", f"row {n}")
    refs = re.findall(r"workspace:\d+", app("list"))
    for ref in (refs[-1], refs[0]):
        app("select-workspace", "--workspace", ref)
        check(f"the list shows {ref} when it is selected", app.until(lambda: app.debug("info").get("listed"), 5), app("list"))
    app("select-workspace", "--workspace", refs[-1])
    app("new-workspace", "--name", "newest", "--focus", "true")
    time.sleep(1)
    check("the list shows a new workspace at its end", "* " in app("list").split("newest")[0].splitlines()[-1] and app.debug("info").get("listed"), app("list"))
check.end()

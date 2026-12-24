#!/usr/bin/env python3
"""Launches the built app in the background and uses it: terminal, tabs, shortcuts, links, control from outside, Claude sessions, restart.

  python3 -I tests/smoke.py dist/pipden.app [screenshot.png]
"""
import json, os, re, subprocess, sys, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from app import App, Checks, SESSION, run

check = Checks()
# Through a link, as ~/.local/bin/pipden is, and with the app closed.
link = os.path.join(os.environ.get("TMPDIR", "/tmp"), f"pipden-version-{os.getpid()}")
os.symlink(os.path.abspath(sys.argv[1]) + "/Contents/Helpers/pipden", link)
try:
    got = subprocess.run([link, "version"], capture_output=True, text=True, env={"PIPDEN_SOCKET": "/nonexistent"})
    want = "pipden " + subprocess.run(["plutil", "-extract", "CFBundleShortVersionString", "raw", sys.argv[1] + "/Contents/Info.plist"], capture_output=True, text=True).stdout.strip()
    check("version without the app", got.returncode == 0 and got.stdout.strip() == want, (got.returncode, got.stdout, got.stderr, want))
finally:
    os.remove(link)

with App(sys.argv[1]) as app:
    app.start()
    app("send", "--", "echo sum $((40+2))\\n")
    check("a command runs", app.until(lambda: "sum 42" in app.screen()), app.screen())

    # The engine's shell integration wraps ssh. pipden has no `ghostty` CLI, so the wrapper must run ssh itself.
    app.write(app.home + "/bin/ssh", '#!/bin/sh\necho "ssh got TERM=$TERM $*"\n', 0o755)
    app("send", "--", "ssh -G somehost\n")
    check("ssh runs with TERM=xterm-256color and the terminal's env", app.until(lambda: "ssh got TERM=xterm-256color -o SendEnv=COLORTERM -o SendEnv=TERM_PROGRAM -o SendEnv=TERM_PROGRAM_VERSION -G somehost" in app.screen().replace("\n", "")), app.screen())
    os.remove(app.home + "/bin/ssh")
    # sudo drops TERMINFO, and root does not know xterm-ghostty, so sudo gets a name every Mac knows.
    app.write(app.home + "/bin/sudo", '#!/bin/sh\necho "sudo got TERM=$TERM $*"\n', 0o755)
    app("send", "--", "rehash; whence -w sudo; sudo -n true\n")
    check("sudo runs with TERM=xterm-256color and nothing added", app.until(lambda: "sudo: function" in app.screen() and "sudo got TERM=xterm-256color -n true" in app.screen()), app.screen())
    app("send", "--", "echo term is $TERM\n")
    check("and the shell keeps its own TERM", app.until(lambda: "term is xterm-ghostty" in app.screen()), app.screen())
    os.remove(app.home + "/bin/sudo")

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
                       ("https://example.com/css?family=A|B", "https://example.com/css?family=A%7CB"),
                       ("https://example.com/X-1)\uc640", "https://example.com/X-1"), ("https://example.com/X-1)\uc640,", "https://example.com/X-1"), ("https://example.com/X-1).", "https://example.com/X-1"),
                       ("https://en.wikipedia.org/wiki/Rust_(game)", "https://en.wikipedia.org/wiki/Rust_(game)"), ("https://en.wikipedia.org/wiki/Rust_(game)\uc774\uc5d0\uc694", "https://en.wikipedia.org/wiki/Rust_(game)"),
                       ('https://example.com/q"\ub77c\uace0', "https://example.com/q"), ("https://example.com/x\u2026", "https://example.com/x"), ("https://example.com/x\u3002", "https://example.com/x"),
                       ("https://example.com/x\uc5d0\uc11c\ub294", "https://example.com/x"), ("https://ko.wikipedia.org/wiki/\uc11c\uc6b8", "https://ko.wikipedia.org/wiki/%EC%84%9C%EC%9A%B8")]:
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

    # Claude Code breaks a long path with a real line break. Both pieces open the whole path, and no piece opens alone.
    app("send", "--", "clear; tput cols > " + app.dir + "/cols\n")
    app.until(lambda: os.path.exists(app.dir + "/cols") and open(app.dir + "/cols").read().strip())
    cols = int(open(app.dir + "/cols").read())
    deep = app.home + "/long-folder-for-wrapping/inner-folder/file-at-the-end.txt"
    os.makedirs(os.path.dirname(deep)); app.write(deep, "hi")
    head, tail = deep[:len(deep) // 2], deep[len(deep) // 2:]
    app("send", "--", f"clear; printf '\\n\\n%s\\n  %s \\uB05D\\n' '{'a' * (cols - len(head) - 3)} {head}' '{tail}'\n")
    app.until(lambda: "\ub05d" in app.screen())
    seen = {}
    for y in range(12, 80, 6):
        for x in range(20, 1600, 30):
            for s in app.debug("linkClick", at=[x, y]).get("opened", []):
                seen.setdefault(s.replace("/private/", "/"), set()).add(y)
    check("a path broken over two lines opens whole from either line", list(seen) == [deep.replace("/private/", "/")] and len(seen[list(seen)[0]]) >= 2, seen)

    app.debug("board", set="echo one\necho two\n")
    app.debug("drop")
    check("several dropped lines are not run without asking", app.until(lambda: app.debug("sheet").get("open")) and "one" not in app.screen(), app.screen())
    app.debug("sheet", text="Cancel")

    # Pictures drawn with kitty graphics (Claude Code's thumbnails): ⌘-click opens a PNG of the picture, ⌥ shows it in Finder.
    app.write(app.dir + "/pic.py", '''import base64, sys
px = bytes([255, 0, 0, 255] * 4 + [0, 0, 255, 255] * 4)
w = sys.stdout.write
w("\\x1b[2J\\x1b[H")
w("\\x1b_Ga=T,f=32,s=4,v=2,c=4,r=2,q=2;" + base64.b64encode(px).decode() + "\\x1b\\\\")
w("\\r\\n\\r\\n\\r\\n\\r\\n")
w("\\x1b_Ga=t,f=32,s=4,v=2,i=42,q=2;" + base64.b64encode(px[::-1]).decode() + "\\x1b\\\\")
w("\\x1b_Ga=p,U=1,i=42,c=2,r=1,q=2\\x1b\\\\")
w("\\x1b[38;5;42m" + "\\U0010EEEE\\u0305" * 2 + "\\x1b[39m\\r\\npictures shown\\r\\n")
sys.stdout.flush()
sys.stdin.readline()
''')
    app("send", "--", f"'{sys.executable}' {app.dir}/pic.py\\n")
    app.until(lambda: "pictures shown" in app.screen())
    def png(path):
        with open(path, "rb") as f:
            head = f.read(24)
        return head[:8] == b"\x89PNG\r\n\x1a\n" and int.from_bytes(head[16:20], "big") == 4 and int.from_bytes(head[20:24], "big") == 2
    got = app.debug("linkClick", at=[6, 6])
    placed = got.get("opened", [""])[0]
    check("a placed picture opens as a PNG", placed.endswith(".png") and png(placed), got)
    shown = [app.debug("linkClick", at=[6, y]).get("opened", []) for y in range(40, 140, 5)]
    other = next((o[0] for o in shown if o and o[0] != placed), "")
    check("a picture drawn with placeholders opens too", other.endswith(".png") and png(other), shown)
    got = app.debug("linkClick", at=[6, 6], option=True)
    check("with ⌥ the picture is shown in Finder", got.get("revealed") == [placed] and not got.get("opened"), got)
    got = app.debug("linkClick", at=[300, 6])
    check("next to it nothing opens", not got.get("opened") and not got.get("revealed"), got)
    app("send", "--", "\\n")

    # A full-screen program that is killed leaves mouse reports, key codes and its page behind. The mouse must not type into the shell then.
    app.write(app.dir + "/tui.py", '''import os, signal, sys, termios, tty, select
tty.setcbreak(0)
sys.stdout.write("\\x1b[?1049h\\x1b[2J\\x1b[?1003h\\x1b[?1006h\\x1b[?1004h\\x1b[>1ufull screen\\r\\n" + sys.argv[1] + "\\r\\n"); sys.stdout.flush()
got = b""
while b"q" not in got:
    got += os.read(0, 1000)
    if b"M" in got: sys.stdout.write("mouse seen\\r\\n"); sys.stdout.flush()
os.kill(os.getpid(), signal.SIGKILL)
''')
    app("send", "--", f"clear; echo before; '{sys.executable}' {app.dir}/tui.py {app.home}/a.txt\\n")
    app.until(lambda: "full screen" in app.screen())
    app.debug("move")
    check("a full-screen program gets the mouse", app.until(lambda: "mouse seen" in app.screen()), app.screen())
    # Claude Code takes the mouse too. ⌘ is not in a mouse report, so ⌘-click still opens what is under it.
    got = next((g for g in (app.debug("linkClick", at=[60, y]) for y in range(4, 60, 6)) if g.get("opened")), {})
    check("⌘-click opens a path while the program has the mouse", same(got.get("opened", []), [app.home + "/a.txt"]), got)
    app("send", "--", "q")
    check("it is killed", app.until(lambda: "illed" in app.screen() or "KILL" in app.screen()), app.screen())
    app.debug("move")
    time.sleep(1)
    app.debug("move")
    app("send", "--", "echo clean $((40+3))\\n")
    check("after that the mouse types nothing and the shell's page is back", app.until(lambda: "clean 43" in app.screen(), 5) and not re.search(r"\d+;\d+M|full screen", app.screen()) and "before" in app.screen(), app.screen())

    # Only programs started in a tab may control the app, unless the user allows more.
    # Choosing a tab is allowed from outside (Dot Buddy shows a session's tab), but only a tab named exactly, by id or by its shell's tty.
    def current():
        for w in json.loads(app("tree", "--json"))["all"]:
            if w["selected"]:
                return next(s["ref"] for p in w["panes"] for s in p["surfaces"] if s["selected"])
    app.debug("insert", text=f"tty > '{app.dir}/tty.txt'")
    app.debug("key", code=36, text="\r")
    app.until(lambda: os.path.exists(app.dir + "/tty.txt") and open(app.dir + "/tty.txt").read().strip())
    tty, first = open(app.dir + "/tty.txt").read().strip(), current()
    other = next(s for s in re.findall(r"surface:\d+", app("list")) if s != first)
    app.debug("outside", on=False)
    check("outside, a tab must be named", "--surface or --tty" in app("select-tab"), app("select-tab"))
    app("select-tab", "--surface", other)
    app.debug("outside", on=True); went = current(); app.debug("outside", on=False)
    app("select-tab", "--tty", tty.removeprefix("/dev/"))
    app.debug("outside", on=True); back = current(); app.debug("outside", on=False)
    check("outside, select-tab by id and by tty", (went, back) == (other, first), (first, other, went, back, tty))
    check("outside, an unknown tty fails", "no tab on" in app("select-tab", "--tty", "ttys999"), app("select-tab", "--tty", "ttys999"))
    check("outside is refused", "did not come from a pipden tab" in app("list") and "did not come from" in app("send", "--surface", first, "x"), app("list"))
    app.debug("insert", text=f"pipden list > '{app.dir}/inside.txt' 2>&1")
    app.debug("key", code=36, text="\r")
    inside = lambda: os.path.exists(app.dir + "/inside.txt") and open(app.dir + "/inside.txt").read()
    check("a tab is allowed", app.until(lambda: "second" in (inside() or "")), inside())
    app.debug("outside", on=True)

    # A Claude with its own CLAUDE_CONFIG_DIR is found, and resumed with it after a restart.
    other = app.home + "/claude two"
    app("send", "--surface", "surface:3", "--", app.fake_claude(other, "busy") + "\\n")
    check("a Claude session is seen", app.until(lambda: "<running>" in app("tree"), 30), app("tree"))

    # Claude can hand its conversation to a background job. Its own file then stays "busy"; the job's file has the state and the conversation.
    JOB = "99999999-8888-7777-6666-555555555555"
    surface = lambda ref: next(s for w in json.loads(app("tree", "--json"))["all"] for p in w["panes"] for s in p["surfaces"] if s["ref"] == ref)
    mine = next(f"{other}/sessions/{n}" for n in os.listdir(other + "/sessions"))
    job = app("new-tab", "--name", "job").split()[-1]
    app("send", "--surface", job, "--", app.fake_claude(other, "idle", JOB, "kind=bg", "jobId=j1") + "\\n")
    app.until(lambda: len(os.listdir(other + "/sessions")) == 2)
    with open(mine) as f:
        d = json.load(f)
    app.write(mine, json.dumps(d | {"parkedJobId": "j1"}))
    parked = lambda: (surface("surface:3").get("claude", {}).get("status"), surface("surface:3").get("session", {}).get("id"), "claude" in surface(job))
    check("a Claude that handed its conversation to a job shows the job's state", app.until(lambda: parked() == ("idle", JOB, False)), parked())
    app.write(mine, json.dumps(d))
    app("close-surface", "--surface", job)
    mine_now = lambda: (surface("surface:3").get("claude", {}).get("status"), surface("surface:3").get("session", {}).get("id"))
    check("and its own again when it takes it back", app.until(lambda: mine_now() == ("running", SESSION)), mine_now())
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

    # × asks once by turning into "Close". It goes back after a few seconds, or when something else is clicked.
    app("new-workspace", "--name", "busy x", "--command", "sleep 600")
    app.until(lambda: "sleep 600" in str(app.debug("programs").get("list")))
    arm = lambda **k: app.debug("arm", text="busy x", **k).get("armed")
    check("× turns into Close", arm(press=True, seconds=2) == "busy x")
    check("and back after a while", app.until(lambda: arm() == "", 5))
    check("× turns into Close again", arm(press=True, seconds=60) == "busy x")
    arm(click=[450, 150])
    check("a click elsewhere puts × back", app.until(lambda: arm() == "", 3))
    arm(press=True)
    arm(press=True)
    check("Close, clicked, closes", app.until(lambda: "busy x" not in app.debug("arm").get("names", ["busy x"]), 3), app("list"))
check.end()

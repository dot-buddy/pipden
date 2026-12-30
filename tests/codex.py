#!/usr/bin/env python3
"""Codex in a tab, without Codex: a stand-in named codex reports its state the way Codex does (OSC 7501 and its title), and a state
database like Codex's holds the conversation. Checks the tab's state, name, notifications, the conversation found and resuming it.

  python3 -I tests/codex.py dist/pipden.app
"""
import json, os, sqlite3, sys, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from app import App, Checks

check = Checks()
THREAD = "01a2c4b7-9f9c-7022-8bbb-df6b0ae0fab5"
with App(sys.argv[1]) as app:
    home = app.home
    # In the usual ~/.codex: the stand-in is /bin/bash, whose environment macOS may not show to other programs.
    codex_home = home + "/.codex"
    os.makedirs(codex_home)
    rollout = codex_home + "/rollout.jsonl"
    with open(rollout, "w") as f:
        f.write(json.dumps({"type": "response_item", "payload": {"type": "message", "role": "user", "content": [{"type": "input_text", "text": "sleep a while"}]}}) + "\n")
        f.write(json.dumps({"type": "event_msg", "payload": {"type": "task_complete", "last_agent_message": "All **set**, slept well."}}) + "\n")
    db = sqlite3.connect(codex_home + "/state_5.sqlite")
    db.execute("CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT, cwd TEXT, title TEXT, name TEXT, updated_at_ms INTEGER, archived INTEGER, source TEXT)")
    def touch():   # Codex writes the conversation when its state changes.
        db.execute("INSERT OR REPLACE INTO threads VALUES (?, ?, ?, 'sleep a while', 'Fake thread', ?, 0, 'cli')", (THREAD, rollout, os.path.realpath(home), int(time.time() * 1000)))
        db.commit()
    # The stand-in waits for a file before each report, so the test decides when the state changes.
    folder = os.path.basename(os.path.realpath(home))
    steps = [("idle", folder), ("working", f"\u280b Fake thread | {folder}"), ("blocked:kind=permission", f"[ ! ] Action Required | Fake thread | {folder}"),
             ("working", f"\u2819 Fake thread | {folder}"), ("done", f"Fake thread | {folder}")]
    script = "".join(f"while [ ! -f {app.dir}/go{i} ]; do sleep 0.1; done; printf '\\033]7501;state={s}:app=codex\\033\\\\\\033]0;{t}\\007'; " for i, (s, t) in enumerate(steps)) + f"while [ ! -f {app.dir}/end ]; do sleep 0.1; done"
    app.write(app.dir + "/fake.sh", script)
    # Codex keeps its limits in its conversation records, Claude's come from a status line script.
    day = home + "/.codex/sessions/" + time.strftime("%Y/%m/%d")
    os.makedirs(day)
    limits = {"primary": {"used_percent": 19.0, "window_minutes": 300, "resets_at": time.time() + 3600},
              "secondary": {"used_percent": 3.0, "window_minutes": 10080, "resets_at": time.time() + 86400}, "plan_type": "team"}
    with open(day + "/rollout-x.jsonl", "w") as f:
        f.write(json.dumps({"type": "event_msg", "payload": {"type": "token_count", "rate_limits": limits}}) + "\n")
    os.makedirs(home + "/.local/state/pipden-usage")
    app.write(home + "/.local/state/pipden-usage/usage.json", json.dumps({"5h": 40, "7d": 12, "r5": time.time() + 3600, "r7": time.time() + 86400}))
    app.start()
    usage = lambda: [(u["name"], u["plan"], u["windows"]) for u in app.debug("info").get("usage", [])]
    check("the sidebar shows Claude's and Codex's usage", app.until(lambda: usage() == [("claude", "", ["5h 40", "7d 12"]), ("codex", "team", ["5h 19", "7d 3"])], 10), usage())
    app.debug("settings", usageCodex=False)
    check("Codex usage can be hidden", app.until(lambda: [u[0] for u in usage()] == ["claude"], 5), usage())
    app.debug("settings", usageClaude=False)
    check("and Claude usage too", app.until(lambda: usage() == [], 5), usage())
    app.debug("settings", usageClaude=True, usageCodex=True)
    check("both come back", app.until(lambda: len(usage()) == 2, 5), usage())
    tab = lambda: next((t for w in json.loads(app("tree", "--json"))["all"] for p in w["panes"] for t in p["surfaces"]), {})
    state = lambda: tab().get("claude", {})
    def go(i):
        touch()
        open(f"{app.dir}/go{i}", "w").close()

    app("send", "--", f"cd ~ && bash {app.dir}/fake.sh --sandbox read-only\n")
    time.sleep(1)
    # Another tab in front: nothing is notified about the tab being looked at, and the app may be in front (as on CI).
    app("new-tab", "--focus", "true")
    go(0)
    check("Codex at its prompt is idle", app.until(lambda: state() == {"agent": "codex", "status": "idle", "pid": state().get("pid")}, 15), tab())
    go(1)
    check("working is Running", app.until(lambda: state().get("status") == "running", 10), tab())
    check("the tab is named after the conversation, without the spinner and the folder", app.until(lambda: tab().get("title") == "Fake thread", 5), tab())
    go(2)
    check("waiting for approval is Ask", app.until(lambda: state().get("status") == "ask", 10), tab())
    check("and the blinking Action Required stays out of the name", tab().get("title") == "Fake thread", tab())
    check("the conversation is found", app.until(lambda: tab().get("session", {}).get("id") == THREAD, 5), tab())
    check("asking notifies", app.until(lambda: any(n["body"] == "Waiting for your answer" for n in app.debug("notes").get("log", [])), 5), app.debug("notes"))
    go(3)
    check("approved, it works again", app.until(lambda: state().get("status") == "running", 10), tab())
    go(4)
    check("done is Idle", app.until(lambda: state().get("status") == "idle", 10), tab())
    check("finishing notifies with the start of the last reply", app.until(lambda: any(n["body"] == "All set, slept well." for n in app.debug("notes").get("log", [])), 5), app.debug("notes"))
    line = app("surface", "resume", "show", "--surface", tab()["ref"])
    check("resuming reopens the conversation in its folder with its options",
          line == f"cd {os.path.realpath(home)} && codex resume {THREAD} --sandbox read-only", line)
    open(f"{app.dir}/end", "w").close()
    check("when Codex ends, the tab has no agent", app.until(lambda: "claude" not in tab(), 15), tab())
check.end()

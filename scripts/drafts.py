#!/usr/bin/env python3
"""Keeps text left unsent in Claude's input box across an update and puts it back (without sending). Tells interrupted Claudes to continue. Called by update.sh.
drafts.py save FILE   drafts.py restore FILE [TAB TEXT]   (TEXT goes to that tab's Claude. the pipden command comes in the CLI environment variable)"""
import json, os, re, subprocess, sys, time
from pathlib import Path

CLI = os.environ["CLI"]
run = lambda *a: subprocess.run([CLI, *a], capture_output=True, text=True).stdout
tabs = lambda: [s for w in json.loads(run("tree", "--json") or '{"all":[]}')["all"] for p in w["panes"] for s in p["surfaces"]]


def draft(tab):
    """Text in the input box (between two rules, starting with ❯). Several lines are joined into one, since sending a line break presses Enter. None if no input box is visible."""
    lines = run("read-screen", "--surface", tab).split("\n")
    for i in range(len(lines) - 1, 0, -1):
        if lines[i].startswith("❯") and lines[i - 1].startswith("───"):
            out = [lines[i][1:]]
            for l in lines[i + 1:]:
                if l.startswith("───"):
                    return re.sub(r"\s+", " ", " ".join(x.strip() for x in out)).strip()
                out.append(l)
    return None


PLACEHOLDER = r'(Try "|Press up to edit)'


def empty(tab):
    """Nothing typed in the input box, seen twice. Text sent while the user is typing lands in the middle of their sentence."""
    for _ in range(2):
        d = draft(tab)
        if d is None or d and not re.match(PLACEHOLDER, d):
            return False
        time.sleep(1)
    return True


RESUME = ("[auto] This session was stopped and restarted while the terminal app was being updated. If work in this conversation or a background command was interrupted, please continue it. "
          "If you had a question waiting, please ask it again. This message is not an approval or an answer.")
mode, path = sys.argv[1:3]
say = sys.argv[3:5]
if mode == "save":
    found = [{"id": t["id"], "title": t["title"], "text": d} for t in tabs() if t.get("claude") and (d := draft(t["id"]))]
    # Placeholder text is not something the user typed.
    found = [f for f in found if not re.match(PLACEHOLDER, f["text"])]
    # Background commands and subagents (files where hooks record the pid) stop too, while that Claude looks idle.
    behind = set()
    for f in (f for k in ("bg", "sub") for f in (Path.home() / ".local/state/pipden-usage" / k).rglob("*")):
        try:
            behind.add(f.read_text().strip())
        except (OSError, UnicodeDecodeError):   # a folder, or a hook just removed it
            pass
    # update.sh talks to the tab that started the update by itself.
    cut = [{"id": t["id"], "title": t["title"]} for t in tabs() if (c := t.get("claude")) and t["id"] != os.environ.get("PIPDEN_TAB_ID")
           and (c["status"] in ("running", "ask") or str(c["pid"]) in behind)]
    json.dump({"drafts": found, "cut": cut}, open(path, "w"), ensure_ascii=False, indent=1)
    print(f"saved unsent texts: {len(found)}, interrupted Claudes: {len(cut)}")
else:
    saved = json.load(open(path))
    left, cut = saved["drafts"], saved["cut"]
    if len(say) == 2 and all(say):
        cut.append({"id": say[0], "title": "the tab that started the update", "text": say[1]})
    end = time.time() + 600   # the user may be typing in one of them
    while (left or cut) and time.time() < end:
        idle = {t["id"] for t in tabs() if t.get("claude", {}).get("status") == "idle"}
        for c in list(cut):
            if c["id"] in idle and empty(c["id"]):
                text = c.get("text", RESUME)
                run("send", "--surface", c["id"], "--", text)
                # Claude can take an Enter that arrives together with the text as part of a paste, so press it separately and check that the text left the box.
                for _ in range(5):
                    time.sleep(1)
                    run("send", "--surface", c["id"], "--", "\\n")
                    time.sleep(1)
                    if not (draft(c["id"]) or "").startswith(text[:20]):
                        print("told to continue:", c["title"])
                        break
                else:
                    print("typed but not sent:", c["title"])
                cut.remove(c)
        for f in list(left):
            if f["id"] in idle and empty(f["id"]):
                # send reads \n as Enter. Double the backslashes to insert them as text. Nothing after -- is read as an option.
                run("send", "--surface", f["id"], "--", f["text"].replace("\\", "\\\\"))
                left.remove(f)
                print("put back:", f["title"])
        time.sleep(2)
    for f in left:
        print("could not put back:", f["title"], f"({len(f['text'])} characters, kept in {path})")
    if not left:
        os.remove(path)   # people paste secrets into prompts
    for c in cut:
        print("could not tell to continue:", c["title"])

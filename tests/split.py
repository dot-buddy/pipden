#!/usr/bin/env python3
"""Two tabs side by side: ⌘D, a tab dropped on the terminal, the line between them, focus, closing, moving, restarting.

  python3 -I tests/split.py dist/pipden.app [screenshot.png]
"""
import json, os, re, sys, time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from app import App, Checks, run
CMD, OPT = 1 << 20, 1 << 19
check = Checks()
with App(sys.argv[1]) as app:
    app.start()
    app.debug("resize", w=1200, h=700); time.sleep(0.5)
    panes = lambda: sorted(app.debug("panes").get("list", []), key=lambda p: p["x"])
    def order():
        return [int(m) for m in re.findall(r"^ +[> ] surface:(\d+)", app("list"), re.M)]
    def selected(): return next((p["ref"] for p in panes() if p["selected"]), None)
    one = panes()
    check("one terminal fills the place", len(one) == 1, one)
    full = one[0]["w"]

    app.debug("key", text="d", mods=CMD, code=2)
    check("⌘D: two side by side", app.until(lambda: len(panes()) == 2, 5), panes())
    l, r = panes()
    check("halves of the same size", abs(l["w"] - r["w"]) <= 2 and l["w"] < full / 2 + 2 and r["x"] > l["x"] + l["w"], (l, r, full))
    check("the new one on the right has the focus", r["selected"] and r["focus"] and not l["focus"], (l, r))
    check("each terminal has half the columns", r["cols"] < one[0]["cols"] * 0.6 and l["cols"] < one[0]["cols"] * 0.6, (l, r, one))
    check("list shows them side by side", f"[beside surface:{l['ref']}]" in app("list") and f"[beside surface:{r['ref']}]" in app("list"), app("list"))
    app("send", "--surface", f"surface:{r['ref']}", "--", "echo RIGHT-$((1+1))\\n")
    app("send", "--surface", f"surface:{l['ref']}", "--", "echo LEFT-$((2+2))\\n")
    check("each side runs its own shell", app.until(lambda: "RIGHT-2" in app.screen("--surface", f"surface:{r['ref']}") and "LEFT-4" in app.screen("--surface", f"surface:{l['ref']}")),
          (app.screen("--surface", f"surface:{r['ref']}"), app.screen("--surface", f"surface:{l['ref']}")))
    check("the right side starts in the same folder", app.until(lambda: app("send", "--surface", f"surface:{r['ref']}", "--", "pwd\\n") and app.home.split("/")[-1] in app.screen("--surface", f"surface:{r['ref']}")), app.screen("--surface", f"surface:{r['ref']}"))

    got = app.debug("press", at=[l["x"] + 60, l["y"] + 60]); time.sleep(0.4)
    check("a click on the left gives it the focus", selected() == l["ref"] and panes()[0]["focus"], (got, panes()))
    app.debug("key", text="\uf703", mods=CMD | OPT, code=124); time.sleep(0.4)
    check("⌘⌥→ goes to the right", selected() == r["ref"] and panes()[1]["focus"], panes())
    app.debug("key", text="\uf702", mods=CMD | OPT, code=123); time.sleep(0.4)
    check("⌘⌥← goes to the left", selected() == l["ref"], panes())
    app.debug("key", text="d", mods=CMD, code=2); time.sleep(0.4)
    check("⌘D again does not make a third", len(panes()) == 2 and len(order()) == 2, (panes(), order()))

    y = l["y"] + 200; x = r["x"] - 1
    app.debug("click", at=[x, y, x - 200, y]); time.sleep(0.5)
    l2, r2 = panes()
    check("dragging the line moves it", abs((l["w"] - l2["w"]) - 200) <= 4 and abs((r2["w"] - r["w"]) - 200) <= 4, (l, r, l2, r2))
    app.debug("click", at=[r2["x"] - 1, y, 10, y]); time.sleep(0.5)
    l3, r3 = panes()
    check("the line stops before a side gets too narrow", l3["w"] >= full * 0.14, (l3, r3, full))
    app.debug("click", at=[panes()[1]["x"] - 1, y, l["x"] + l["w"] - 200, y]); time.sleep(0.5)
    l4, r4 = panes()

    app.debug("key", text="t", mods=CMD, code=17)
    check("a new tab stands alone", app.until(lambda: len(panes()) == 1 and panes()[0]["w"] >= full - 2, 5), panes())
    alone = panes()[0]["ref"]
    check("it goes after the pair, not between", order() == [l["ref"], r["ref"], alone], order())
    app("select-tab", "--surface", f"surface:{r['ref']}"); time.sleep(0.4)
    check("selecting one of the pair shows both", len(panes()) == 2 and selected() == r["ref"], panes())
    check("hidden, the pair kept its sizes", [p["w"] for p in panes()] == [l4["w"], r4["w"]], (panes(), l4, r4))

    # Drag a tab from the tab bar onto the terminal: it goes beside the tab that was on screen.
    app("select-tab", "--surface", f"surface:{alone}"); time.sleep(0.4)
    app.debug("key", text="t", mods=CMD, code=17); time.sleep(0.6)
    newest = selected()
    app("select-tab", "--surface", f"surface:{alone}"); time.sleep(0.4)
    frames = app.debug("tabFrames")["list"]; idx = order().index(newest); f = frames[idx]
    st = panes()[0]
    app.debug("click", at=[f[0] + f[2] / 2, f[1] + f[3] / 2, st["x"] + st["w"] * 0.75, st["y"] + st["h"] / 2]); time.sleep(0.6)
    ps = panes()
    check("a tab dropped on the right half goes beside, on the right", len(ps) == 2 and ps[0]["ref"] == alone and ps[1]["ref"] == newest and selected() == newest, (ps, order()))
    check("the dropped tab moved next to it", order()[-2:] == [alone, newest], order())
    # Drop it on the left half instead: the sides change.
    frames = app.debug("tabFrames")["list"]; f = frames[order().index(newest)]
    app("select-tab", "--surface", f"surface:{alone}"); time.sleep(0.4)
    st = panes()
    app.debug("click", at=[f[0] + f[2] / 2, f[1] + f[3] / 2, st[0]["x"] + 40, st[0]["y"] + 100]); time.sleep(0.6)
    ps = panes()
    check("a tab dropped on the left half goes on the left", len(ps) == 2 and ps[0]["ref"] == newest and ps[1]["ref"] == alone, (ps, order()))
    # Dragging it along the tab bar, away from its partner, makes it a tab of its own again.
    frames = app.debug("tabFrames")["list"]; i = order().index(newest); f = frames[i]; first = frames[0]
    app.debug("click", at=[f[0] + f[2] / 2, f[1] + f[3] / 2, first[0] + 5, f[1] + f[3] / 2]); time.sleep(0.6)
    check("dragged away in the tab bar, it stands alone", order()[0] == newest and len(panes()) == 1, (order(), panes()))

    # Dragging a tab across a pair leaves the pair together.
    app("select-tab", "--surface", f"surface:{l['ref']}"); time.sleep(0.4)
    before = order()
    frames = app.debug("tabFrames")["list"]; last = frames[-1]; f = frames[0]
    app.debug("click", at=[f[0] + f[2] / 2, f[1] + f[3] / 2, last[0] + last[2] - 5, f[1] + f[3] / 2]); time.sleep(0.6)
    check("a tab dragged across a pair hops over it", order()[-1] == before[0] and f"[beside surface:{r['ref']}]" in app("list"), (before, order(), app("list")))
    # Slowly, one step at a time: it passes the pair once and does not go back and forth.
    frames = app.debug("tabFrames")["list"]; lone = order()[-1]; f = frames[-1]; y = f[1] + f[3] / 2
    check("(the pair is at the front)", order()[:2] == [l["ref"], r["ref"]], order())
    app.debug("mouse", text="down", at=[f[0] + f[2] / 2, y])
    seen = []
    for k in range(1, 61):
        x = f[0] + f[2] / 2 - k * (f[0] - frames[0][0]) / 60
        for _ in range(2):
            app.debug("mouse", text="drag", at=[x, y]); seen.append(order().index(lone))
    app.debug("mouse", text="up", at=[x, y]); time.sleep(0.5)
    flips = sum(1 for a, b in zip(seen, seen[1:]) if b > a)
    check("dragged slowly across a pair, it never jumps back", flips == 0 and seen[-1] == 0 and f"[beside surface:{r['ref']}]" in app("list"), (seen, order(), app("list")))
    # Closing one side gives the other the whole place.
    app("select-tab", "--surface", f"surface:{r['ref']}"); time.sleep(0.4)
    app("close-surface", "--surface", f"surface:{r['ref']}"); time.sleep(0.6)
    ps = panes()
    check("closing one side: the other fills the place", len(ps) == 1 and ps[0]["ref"] == l["ref"] and ps[0]["w"] >= full - 2, ps)
    app.debug("key", text="t", mods=CMD | (1 << 17), code=17); time.sleep(0.8)
    check("⌘⇧T brings it back as a tab of its own", len(panes()) == 1 and len(order()) == 4, (panes(), order()))

    # From outside: next to the tab on screen, without taking the focus.
    app("select-tab", "--surface", f"surface:{l['ref']}"); time.sleep(0.4)
    out = app("new-tab", "--beside", "right", "--command", "echo FROM-CLI")
    ref = int(out.split("surface:")[1])
    check("new-tab --beside right", app.until(lambda: len(panes()) == 2, 5) and panes()[1]["ref"] == ref and selected() == l["ref"], (out, panes()))
    check("its command runs", app.until(lambda: "FROM-CLI" in app.screen("--surface", f"surface:{ref}")), app.screen("--surface", f"surface:{ref}"))
    check("--beside twice is refused", "already" in app("new-tab", "--beside", "left"), "")
    app.debug("key", text="d", mods=CMD | (1 << 17), code=2); time.sleep(0.4)
    check("⌘⇧D unsplits", len(panes()) == 1, panes())
    n = len(order())
    app.debug("key", text="d", mods=CMD | (1 << 17), code=2); time.sleep(0.3)
    check("⌘⇧D with nothing split does nothing", len(panes()) == 1 and len(order()) == n, (panes(), order()))
    app("select-tab", "--surface", f"surface:{ref}"); time.sleep(0.3)
    app.debug("menu", text="Split Right", fire=True); time.sleep(0.6)
    pair = [p["ref"] for p in panes()]
    ratio = panes()[0]["w"]

    # After a restart the pair and the place of the line come back.
    app.stop(); app.start(); app.debug("resize", w=1200, h=700); time.sleep(1)
    side = re.findall(r"surface:(\d+) .*\[beside surface:(\d+)\]", app("list"))
    if side: app("select-tab", "--surface", f"surface:{side[0][0]}"); time.sleep(0.6)
    ps = panes()
    check("after a restart, still side by side, the line in its place", len(ps) == 2 and abs(ps[0]["w"] - ratio) <= 2, (ps, ratio, app("list")))

    # More: window size, sidebar, full screen, programs, other workspaces, closing and reopening a workspace.
    ps = panes(); share = ps[0]["w"] / (ps[0]["w"] + ps[1]["w"])
    app.debug("resize", w=1500, h=760); time.sleep(0.6)
    ps2 = panes(); share2 = ps2[0]["w"] / (ps2[0]["w"] + ps2[1]["w"])
    check("a wider window keeps the share", len(ps2) == 2 and abs(share - share2) < 0.01 and ps2[1]["x"] + ps2[1]["w"] >= 1498, (ps, ps2))
    app.debug("key", text="b", mods=CMD, code=11); time.sleep(0.6)
    ps3 = panes()
    check("without the sidebar both sides grow", len(ps3) == 2 and ps3[0]["x"] == 0 and ps3[0]["w"] > ps2[0]["w"], (ps2, ps3))
    app.debug("key", text="b", mods=CMD, code=11); time.sleep(0.4)
    app.debug("full", on=True); time.sleep(0.5)
    check("full screen layout keeps both", len(panes()) == 2, panes())
    app.debug("full", on=False); time.sleep(0.3)
    a, b = [p["ref"] for p in panes()]
    app("send", "--surface", f"surface:{b}", "--", "vi -u NONE\\n")
    app.until(lambda: "~" in app.screen("--surface", f"surface:{b}"), 5)
    app("send", "--surface", f"surface:{b}", "--", "iRIGHTSIDE")
    app("send", "--surface", f"surface:{a}", "--", "echo LEFTSIDE\\n")
    check("a full-screen program on one side, a shell on the other", app.until(lambda: "RIGHTSIDE" in app.screen("--surface", f"surface:{b}") and "LEFTSIDE" in app.screen("--surface", f"surface:{a}"), 5) and "LEFTSIDE" not in app.screen("--surface", f"surface:{b}"),
          (app.screen("--surface", f"surface:{a}"), app.screen("--surface", f"surface:{b}")))
    app("send-key", "--surface", f"surface:{b}", "esc"); app("send", "--surface", f"surface:{b}", "--", ":q!\\n")
    check("the program on the right ended", app.until(lambda: "RIGHTSIDE" not in app.screen("--surface", f"surface:{b}"), 5), app.screen("--surface", f"surface:{b}"))
    if len(sys.argv) > 2:
        time.sleep(0.5); run("screencapture", "-x", "-o", "-l", str(app.debug("info").get("window")), sys.argv[2])
    # Moved to another workspace, it leaves the pair; the other fills the place.
    app("new-workspace", "--name", "other"); time.sleep(0.4)
    app("select-tab", "--surface", f"surface:{a}"); time.sleep(0.4)
    ws2 = re.findall(r"workspace:(\d+)  other", app("list"))[0]
    # The way a drop on the sidebar does it.
    app("debug", json.dumps({"do": "moveTab", "surface": b, "workspace": int(ws2)}))
    time.sleep(0.5)
    check("moved to another workspace, the pair ends", "[beside" not in app("list"), app("list"))
    # A closed workspace comes back with its pair.
    app("select-tab", "--surface", f"surface:{a}"); time.sleep(0.3)
    app.debug("key", text="d", mods=CMD, code=2); time.sleep(0.5)
    wsref = [m for m in re.findall(r"^[* ] workspace:(\d+)", app("list"), re.M)]
    cur = re.findall(r"^\* workspace:(\d+)", app("list"), re.M)[0]
    app("close-workspace", "--workspace", f"workspace:{cur}"); time.sleep(0.5)
    app.debug("key", text="t", mods=CMD | (1 << 17), code=17); time.sleep(0.8)
    side = re.findall(r"surface:(\d+) .*\[beside surface:(\d+)\]", app("list"))
    if side: app("select-tab", "--surface", f"surface:{side[0][0]}"); time.sleep(0.5)
    check("⌘⇧T brings a closed workspace back with its pair", len(side) == 2 and len(panes()) == 2, (app("list"), panes()))
    check.end()

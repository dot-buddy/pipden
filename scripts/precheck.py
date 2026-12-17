#!/usr/bin/env python3
"""Reads a pull request against CONTRIBUTING.md and leaves one comment with what to look at.

  python3 -I scripts/precheck.py pr.diff body.md [--post]      (--post needs gh, REPO and PR)

Runs from pull_request_target with this file from the base branch. The pull request is only read as text, never checked out or run,
and nothing from it but file names gets into the comment.
"""
import json, os, re, subprocess, sys

MARK = "<!-- pipden precheck -->"
GUIDE = "https://github.com/dot-buddy/pipden/blob/main/CONTRIBUTING.md"
NETWORK = re.compile(r"URLSession|URLRequest|NWConnection|NWListener|CFStream|AF_INET")
NETWORK_OK = {"Sources/pipden/App/Release.swift"}     # the update check
TEXT = re.compile(r'(?:NSMenuItem\(title:|ActionItem\(|labelWithString:|checkboxWithTitle:|withTitle:|\.stringValue\s*=|\.title\s*=|messageText\s*=|informativeText\s*=)\s*"[^"\\]*[A-Za-z]{2}')
HANGUL = re.compile("[\uac00-\ud7a3]")
TRUST = re.compile(r"Process\(\)|posix_spawn|NSAppleScript|\.claude|UsageDescription|entitlements|getsockopt|allowOutside|codesign|publicKey")
IMPACT = re.compile(r"security|privacy|permission", re.I)


def parse(diff):
    """{path: [added lines]}"""
    files, path = {}, None
    for line in diff.splitlines():
        if line.startswith("diff --git "):
            m = re.match(r"diff --git a/(.+) b/(.+)$", line)
            path = m[2] if m else None
            files.setdefault(path, [])
        elif path and line.startswith("+") and not line.startswith("+++ "):
            files[path].append(line[1:])
    files.pop(None, None)
    return files


def names(paths):
    paths = sorted(re.sub(r"[^\w./+-]", "?", p) for p in paths)
    return ", ".join(f"`{p}`" for p in paths[:5]) + (" …" if len(paths) > 5 else "")


def findings(files, body):
    code = {p: [re.sub(r"(^|\s)//.*$", "", l) for l in ls] for p, ls in files.items() if p.startswith("Sources/") and p.endswith(".swift")}
    having = lambda rx, where: {p for p, ls in where.items() if any(rx.search(l) for l in ls)}
    out = []
    if net := having(NETWORK, code) - NETWORK_OK:
        out.append(f"**Network access** in {names(net)}. pipden only connects for the update check.")
    if bare := having(TEXT, code):
        out.append(f"**Text on screen without `L(\"…\")`** in {names(bare)}.")
    if korean := having(HANGUL, {p: ls for p, ls in files.items() if p.startswith(("Sources/", "scripts/", "tests/", ".github/")) and not p.endswith("TerminalView.swift")}):
        out.append(f"**Text that is not English** in {names(korean)}. Code and comments are in English.")
    if (trust := having(TRUST, code)) and not IMPACT.search(body):
        out.append(f"**Security impact?** {names(trust)} changes what the app runs, reads or accepts. Please add a line about it to the description.")
    if any(l.strip() for ls in code.values() for l in ls) and not any(p.startswith("tests/") for p in files):
        out.append("**No test changed.** If the change can be checked from outside, please add a line to `tests/smoke.py`.")
    if ci := {p for p in files if p.startswith((".github/", "scripts/", "patches/")) or p in ("install.sh", "VERSION")}:
        out.append(f"**Build, install or release files** changed: {names(ci)}. The maintainer reads these line by line.")
    return out


def comment(found):
    text = [MARK, "### Pre-check", ""]
    text += [f"A few things to look at against [CONTRIBUTING.md]({GUIDE}). They are hints, not blockers:", "", *("- " + f for f in found)] if found else [f"Nothing to point out against [CONTRIBUTING.md]({GUIDE}). Thanks!"]
    return "\n".join(text + ["", "<sub>Automatic, updated on every push.</sub>"]) + "\n"


def post(repo, pr, text):
    """One comment per pull request, edited after the first time."""
    def gh(*a, **k):
        return subprocess.run(["gh", "api", *a], capture_output=True, text=True, check=True, **k).stdout
    ids = gh(f"repos/{repo}/issues/{pr}/comments", "--paginate", "--jq", f'.[] | select(.user.login == "github-actions[bot]" and (.body | contains("{MARK}"))) | .id').split()
    where = ["-X", "PATCH", f"repos/{repo}/issues/comments/{ids[0]}"] if ids else ["-X", "POST", f"repos/{repo}/issues/{pr}/comments"]
    gh(*where, "--input", "-", input=json.dumps({"body": text}))


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    with open(sys.argv[1], encoding="utf-8", errors="replace") as f, open(sys.argv[2], encoding="utf-8", errors="replace") as b:
        result = comment(findings(parse(f.read()), b.read()))
    print(result)
    if "--post" in sys.argv:
        post(os.environ["REPO"], os.environ["PR"], result)

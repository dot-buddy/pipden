#!/usr/bin/env python3
"""The rules of scripts/precheck.py."""
import os, sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "scripts"))
import precheck


def found(path, line, body="", more=""):
    return " ".join(precheck.findings(precheck.parse(f"diff --git a/{path} b/{path}\n--- a/{path}\n+++ b/{path}\n@@ -1 +1 @@\n-old\n+{line}\n{more}"), body))


APP = "Sources/pipden/UI/Sidebar.swift"
TEST = "diff --git a/tests/smoke.py b/tests/smoke.py\n+x\n"
assert "Network access" in found(APP, "let s = URLSession.shared")
assert "Network access" not in found(APP, "// URLSession is not used here")
assert "Network access" not in found("Sources/pipden/App/Release.swift", "let s = URLSession.shared")
assert "without `L(" in found(APP, 'a.messageText = "Quit pipden?"')
assert "without `L(" not in found(APP, 'a.messageText = L("Quit pipden?")')
assert "not English" in found(APP, "// \uac00\ub098")
assert "Security impact" in found(APP, "let p = Process()")
assert "Security impact" not in found(APP, "let p = Process()", body="No security impact: it only runs ls.")
assert "No test changed" in found(APP, "let a = 1")
assert found(APP, "let a = 1", more=TEST) == ""
assert found("README.md", "Process() URLSession") == ""
assert "line by line" in found("install.sh", "echo hi")
assert "`" not in precheck.names({"a`b"}).strip("`")                    # a file name cannot break out of its quotes
print("ok")

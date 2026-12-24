"""Runs a copy of the app for a test: in the background, with its own state, home folder and clipboard. Needs a build made without PIPDEN_RELEASE."""
import json, os, shutil, subprocess, sys, tempfile, time


SESSION = "11111111-2222-3333-4444-555555555555"
FAKE_CLAUDE = '''import json, os, sys, time
now = time.time() * 1000
with open(os.environ["CLAUDE_CONFIG_DIR"] + "/sessions/%d.json" % os.getpid(), "w") as f:
    json.dump(dict(pid=os.getpid(), sessionId=sys.argv[1], cwd=os.getcwd(), startedAt=now, updatedAt=now, status=sys.argv[2], kind="interactive")
              | dict(a.split("=", 1) for a in sys.argv[3:]), f)
print("─" * 20 + "\\n❯ \\n" + "─" * 20, flush=True)
time.sleep(600)
'''


def run(*a, **k):
    return subprocess.run(a, capture_output=True, text=True, **k)


class App:
    def __init__(self, source):
        self.dir = os.path.realpath(tempfile.mkdtemp(prefix="pd", dir="/tmp"))     # short: a socket path may have 103 characters
        self.app, self.state, self.home = self.dir + "/app/pipden.app", self.dir + "/s", self.dir + "/home"
        os.makedirs(self.home + "/bin"), os.makedirs(self.dir + "/app"), os.makedirs(self.state)
        run("ditto", source, self.app)
        self.cli = self.app + "/Contents/Helpers/pipden"
        self.env = {k: v for k, v in os.environ.items() if not k.startswith("PIPDEN_")} | {"PIPDEN_SOCKET": self.state + "/control.sock"}
        self.extra = {}
        # A shell that does not depend on whose Mac this is (login puts HOME back to the real one), and a stand-in for Claude that says how it was called.
        self.write(self.home + "/.zshrc", f"export PATH='{self.home}/bin':$PATH PS1='> '\nsource $GHOSTTY_RESOURCES_DIR/shell-integration/zsh/ghostty-integration\n")
        self.write(self.home + "/bin/shell", f"#!/bin/sh\nexport HOME='{self.home}' ZDOTDIR='{self.home}'\nexec /bin/zsh -il\n", 0o755)
        os.makedirs(self.home + "/.config/pipden")
        self.write(self.home + "/.config/pipden/config.ghostty", f"command = {self.home}/bin/shell\n")
        self.write(self.home + "/bin/claude", '#!/bin/sh\necho "claude was called: dir=$CLAUDE_CONFIG_DIR args=$*"\n', 0o755)

    def fake_claude(self, folder, status, session=SESSION, *fields):
        """A command that looks like a running Claude whose CLAUDE_CONFIG_DIR is this folder. fields: key=value added to its file."""
        os.makedirs(folder + "/sessions", exist_ok=True), os.makedirs(folder + "/projects/x", exist_ok=True)
        self.write(f"{folder}/projects/x/{session}.jsonl", "{}\n")
        self.write(self.dir + "/fake.py", FAKE_CLAUDE)
        return f"CLAUDE_CONFIG_DIR='{folder}' '{sys.executable}' {self.dir}/fake.py {session} {status} {' '.join(fields)}"

    @staticmethod
    def write(path, text, mode=0o644):
        with open(path, "w") as f:
            f.write(text)
        os.chmod(path, mode)

    def start(self):
        env = dict(HOME=self.home, CFFIXED_USER_HOME=self.home, PIPDEN_BACKGROUND="1", PIPDEN_HOME=self.state, PIPDEN_PASTEBOARD="pipden-test") | self.extra
        run("/usr/bin/open", "-g", "-n", self.app, *[x for k, v in env.items() for x in ("--env", f"{k}={v}")], env={"PATH": "/usr/bin:/bin"})
        self.wait_up()

    def wait_up(self):
        assert self.until(lambda: run(self.cli, "ping", env=self.env).returncode == 0, 60), "the app did not answer"
        time.sleep(2)

    def stop(self):
        for p in self.pids():
            run("kill", p)
        self.until(lambda: not self.pids(), 15)

    def pids(self):
        return run("pgrep", "-f", f"^{self.app}/Contents/MacOS/pipden").stdout.split()

    def __call__(self, *a):
        r = run(self.cli, *a, env=self.env)
        return (r.stdout + r.stderr).strip()

    def debug(self, do, **k):
        out = self("debug", json.dumps(dict(k, do=do)))
        try:
            return json.loads(out)
        except ValueError:
            return {"error": out}

    def screen(self, *a):
        return self("read-screen", *a)

    @staticmethod
    def until(f, seconds=20):
        end = time.time() + seconds
        while time.time() < end:
            if f():
                return True
            time.sleep(0.5)
        return False

    def __enter__(self):
        return self

    def __exit__(self, *_):
        self.stop()
        shutil.rmtree(self.dir, ignore_errors=True)


class Checks:
    failed = 0

    def __call__(self, name, ok, seen=""):
        print(("ok    " if ok else "FAIL  ") + name + ("" if ok else f"\n      saw: {str(seen)[:600]}"), flush=True)
        self.failed += not ok

    def end(self):
        raise SystemExit(f"{self.failed} failed" if self.failed else 0)

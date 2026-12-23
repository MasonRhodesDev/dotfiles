import json
import os
import shutil
import subprocess
import sys
import tempfile
import time

VALUES = {"FIXTURE_TOKEN": "SENTINEL-one", "FIXTURE_KEY": "SENTINEL-two\nexport DISPLAY=SENTINEL", "NODE_AUTH_TOKEN": "SENTINEL-three"}
LATER = {**VALUES, "FIXTURE_LATER": "SENTINEL-four"}
OTHERS = {"PATH": "/fixture/bin", "DISPLAY": ":7", "WAYLAND_DISPLAY": "wayland-7", "DBUS_SESSION_BUS_ADDRESS": "unix:path=/fixture/bus",
          "XDG_RUNTIME_DIR": "/fixture/run", "OWNER_TOKEN": "the owner's own"}

SYSTEMCTL = """#!{python} -I
import json, os, sys
home = os.environ["HOME"]
with open(home + "/argv", "a") as f:
    f.write(json.dumps(sys.argv[1:]) + "\\n")
if os.path.exists(home + "/systemctl-fails"):
    sys.exit(1)
user, verb, *names = sys.argv[1:]
with open(home + "/manager") as f:
    held = json.load(f)
if user != "--user" or not names:
    sys.exit(1)
if verb == "import-environment":
    held.update((name, os.environ[name]) for name in names)
elif verb == "unset-environment":
    held = dict(item for item in held.items() if item[0] not in names)
else:
    sys.exit(1)
with open(home + "/manager.new", "w") as f:
    json.dump(held, f)
os.replace(home + "/manager.new", home + "/manager")
"""
SOURCE = """#!{python} -I
import os, time
said = None
while True:
    with open(os.environ["HOME"] + "/project") as f:
        now = f.read()
    if now != said:
        print(now, flush=True)
        said = now
    time.sleep(0.1)
"""


class Session:
    def __init__(self, setup):
        self.setup = setup
        self.home = tempfile.mkdtemp(prefix="home.")
        self.switch = os.path.join(self.home, setup["switch"])
        self.writer = None
        self.said = open(os.path.join(self.home, "said"), "w+")
        os.makedirs(os.path.dirname(self.switch))
        os.makedirs(os.path.join(self.home, "bin"))
        for name, text in (("bin/systemctl", SYSTEMCTL), ("source", SOURCE)):
            path = os.path.join(self.home, name)
            with open(path, "w") as f:
                f.write(text.replace("{python}", shutil.which("python3")))
            os.chmod(path, 0o755)
        self.put("wanted", {})
        self.put("manager", OTHERS)
        self.put("project", VALUES)
        self.env = {"HOME": self.home, "PATH": f"{self.home}/bin:{os.environ['PATH']}", "DOTFILES_SESSION_INTERVAL": "1"}

    def put(self, name, value):
        path = os.path.join(self.home, name)
        with open(path + ".new", "w") as f:
            json.dump(value, f)
        os.replace(path + ".new", path)

    def start(self):
        command = [*self.setup["writer"], f"{self.home}/source", "false", f"{self.home}/wanted", self.setup["mode"]]
        self.writer = subprocess.Popen(command, env=self.env, stdout=self.said, stderr=self.said, start_new_session=True)

    def stop(self):
        os.killpg(self.writer.pid, 15)
        self.writer.wait()

    def switch_on(self):
        open(self.switch, "w").close()

    def activate(self):
        script = 'set -eu\nrun() { "$@"; }\nwarnEcho() { echo "$@"; }\n' + self.setup["activation"]
        return subprocess.run(["bash", "-c", script], env=self.env, stdout=self.said, stderr=self.said, timeout=30).returncode

    def warned(self):
        self.said.seek(0)
        return "session env: the synced names may still be in the systemd user session" in self.said.read()

    def systemctl_fails(self, fails):
        marker = os.path.join(self.home, "systemctl-fails")
        open(marker, "w").close() if fails else os.remove(marker)

    def service(self):
        with open(os.path.join(self.home, "manager")) as f:
            given = json.load(f)
        out = subprocess.run([shutil.which("python3"), "-I", "-c", "import json, os; print(json.dumps(dict(os.environ)))"],
                             env=given, capture_output=True, text=True, timeout=30).stdout
        return {name: value for name, value in json.loads(out).items() if name != "LC_CTYPE"}

    def gets(self, wanted):
        for _ in range(60):
            if self.service() == wanted:
                return True
            time.sleep(0.1)
        return False

    def keeps(self, wanted):
        return all(self.service() == wanted or time.sleep(0.1) for _ in range(20))

    def leaked(self):
        self.said.seek(0)
        with open(os.path.join(self.home, "argv")) as f:
            return "SENTINEL" in f.read() + self.said.read()


def main():
    with open(sys.argv[1]) as f:
        setup = json.load(f)
    failures = []

    def expect(what, ok):
        print("ok  " if ok else "FAIL", what)
        if not ok:
            failures.append(what)

    session = Session(setup)
    session.start()
    expect("switch off: a new service has every key and every other variable", session.gets({**OTHERS, **VALUES}))
    session.switch_on()
    expect("switch on: a new service has no key, and every other variable is untouched", session.gets(OTHERS))
    session.put("project", LATER)
    expect("switch on: a key added later does not reach a new service", session.keeps(OTHERS))
    session.put("manager", {**OTHERS, **VALUES})
    expect("switch on: keys that something else copies back are removed again", session.gets(OTHERS))
    session.stop()
    session.put("manager", {**OTHERS, **LATER})
    session.start()
    expect("switch on: a restarted writer removes what an earlier one left", session.gets(OTHERS))
    os.remove(session.switch)
    expect("undo: with the switch file deleted, a new service has every key again", session.gets({**OTHERS, **LATER}))
    expect("undo: the keys stay", session.keeps({**OTHERS, **LATER}))
    session.stop()
    expect("the writer prints no value and puts none on a command line", not session.leaked())

    session = Session(setup)
    session.start()
    expect("before the switch, the user session has every key", session.gets({**OTHERS, **VALUES}))
    session.stop()
    session.switch_on()
    expect("the switch removes the keys itself, without the writer", session.activate() == 0 and session.service() == OTHERS)
    expect("the switch is safe to run twice", session.activate() == 0 and session.service() == OTHERS)
    expect("a switch that removed the keys prints no warning", not session.warned())
    session.put("manager", {**OTHERS, **VALUES})
    session.systemctl_fails(True)
    expect("with a failing systemctl the switch still succeeds and warns that the keys may remain", session.activate() == 0 and session.warned())
    session.start()
    expect("with a failing systemctl the sync keeps running", session.keeps({**OTHERS, **VALUES}) and session.writer.poll() is None)
    session.systemctl_fails(False)
    expect("the sync removes the keys once systemctl works again", session.gets(OTHERS))
    session.stop()
    os.remove(os.path.join(session.home, ".config/dotfiles/env.sh"))
    expect("the switch works on a machine that never wrote a session env", session.activate() == 0 and session.service() == OTHERS)
    expect("the switch prints no value and puts none on a command line", not session.leaked())

    if failures:
        sys.exit(f"{len(failures)} failed")


main()

import json
import os
import pty
import shutil
import subprocess
import sys
import tempfile
import time

VALUES = {"FIXTURE_TOKEN": "SENTINEL-one", "FIXTURE_KEY": "SENTINEL-two\nSENTINEL 'three'", "NODE_AUTH_TOKEN": "SENTINEL-four"}
PATH = os.environ["PATH"]
SHOW = "python3 -I -c 'import json, os; print(\"<<\" + json.dumps(dict(os.environ)) + \">>\")'"
CAPTURE = "printf '<<'; env -0; printf '>>'"
PROBE = {"ORCA_SHELL_PATH_PROBE": "1"}
CLAUDE = {"CLAUDECODE": "1"}
AGENT_NAMES = ["ORCA_SHELL_PATH_PROBE", "ORCA_AGENT_SESSION_ID", "CLAUDECODE", "AI_AGENT", "CODEX_THREAD_ID", "OPENCODE"]
WITHOUT_AGENT_NAMES = " ".join(["env", *(f"-u {name}" for name in AGENT_NAMES)])
STATE = 'echo "$? $- $BASHOPTS $SHELLOPTS"; exit 7'


class Home:
    def __init__(self, setup, env_sh, switched):
        self.path = tempfile.mkdtemp(prefix="home.")
        self.switch = os.path.join(self.path, setup["switch"])
        self.env_sh = os.path.join(self.path, ".config/dotfiles/env.sh")
        for name, source in setup["files"].items():
            target = os.path.join(self.path, name)
            os.makedirs(os.path.dirname(target), exist_ok=True)
            shutil.copyfile(source, target)
        os.makedirs(os.path.dirname(self.env_sh))
        with open(self.env_sh, "w") as f:
            f.write(env_sh)
        os.makedirs(os.path.join(self.path, ".local/bin"))
        claude = os.path.join(self.path, ".local/bin/claude")
        with open(claude, "w") as f:
            f.write(f"#!/bin/sh\n[ $# = 0 ] || exec python3 -I -c 'import json, sys; print(\"<<\" + json.dumps(sys.argv[1:]) + \">>\"); sys.exit(37)' \"$@\"\n{SHOW}\n")
        os.chmod(claude, 0o755)
        if switched:
            open(self.switch, "w").close()

    def base(self, given):
        return {"HOME": self.path, "PATH": PATH, "TERM": "dumb", **given}

    def loaded(self):
        return {**VALUES, "BASH_ENV": self.env_sh}

    def piped(self, *argv, **given):
        return subprocess.run(argv, env=self.base(given), stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True, timeout=30).stdout

    def terminal(self, *argv, **given):
        pid, fd = pty.fork()
        if pid == 0:
            os.execvpe(argv[0], argv, self.base(given))
        out = b""
        while True:
            try:
                chunk = os.read(fd, 65536)
            except OSError:
                break
            if not chunk:
                break
            out += chunk
        os.waitpid(pid, 0)
        os.close(fd)
        return out.decode()

    def orca(self, **given):
        out = self.piped("bash", "-ilc", CAPTURE, **given)
        pairs = out.split("<<", 1)[1].rsplit(">>", 1)[0].split("\0")
        return dict(pair.split("=", 1) for pair in pairs if "=" in pair)

    def tool(self, command, **marks):
        captured = self.orca(**PROBE)
        captured.pop("ORCA_SHELL_PATH_PROBE", None)
        return self.piped("bash", "-c", command, **{**captured, **marks})


def shown(out):
    return json.loads(out.split("<<", 1)[1].rsplit(">>", 1)[0])


OWNER = {
    "a login shell in a terminal": lambda h: shown(h.terminal("bash", "-lic", SHOW)),
    "a shell in a terminal": lambda h: shown(h.terminal("bash", "-ic", SHOW)),
    "a script started in a terminal": lambda h: shown(h.terminal("bash", "-lic", "bash -c \"$SHOW\"", SHOW=SHOW)),
    "a terminal that inherits the agents' variables, after the way out in the README": lambda h: shown(
        h.terminal("bash", "-lic", f'{WITHOUT_AGENT_NAMES} bash -lic "$SHOW"', SHOW=SHOW, **dict.fromkeys(AGENT_NAMES, "1"))),
    "a login shell without a terminal, started in one": lambda h: shown(h.terminal("bash", "-lic", "bash -lc \"$SHOW\" < /dev/null", SHOW=SHOW)),
}
AGENT = {
    "Orca's capture": lambda h: h.orca(**PROBE),
    "Orca's capture, when Orca holds the values": lambda h: h.orca(**PROBE, **VALUES),
    "Orca's capture under another variable name": lambda h: h.orca(),
    "a tool shell": lambda h: shown(h.tool(SHOW, **CLAUDE)),
    "a login shell in a tool shell": lambda h: shown(h.tool("bash -lc \"$SHOW\"", SHOW=SHOW, **CLAUDE)),
    "an interactive login shell in a tool shell": lambda h: shown(h.tool("bash -lic \"$SHOW\"", SHOW=SHOW, **CLAUDE)),
    "a tool shell that sources env.sh": lambda h: shown(h.tool(f". ~/.config/dotfiles/env.sh; {SHOW}", **CLAUDE)),
    "a tool shell of a Claude that holds the values": lambda h: shown(h.piped("bash", "-c", SHOW, **h.loaded(), **CLAUDE)),
    "a tool shell of a Codex that holds the values": lambda h: shown(h.piped("bash", "-c", SHOW, **h.loaded(), CODEX_THREAD_ID="x")),
    "a tool shell of an OpenCode that holds the values": lambda h: shown(h.piped("bash", "-c", SHOW, **h.loaded(), OPENCODE="1")),
    "claude typed in a terminal": lambda h: shown(h.terminal("bash", "-lic", "claude")),
    "claude typed in a terminal with another IFS": lambda h: shown(h.terminal("bash", "-lic", "IFS=$'\\n'; claude")),
    **{f"the owner's terminal that inherits {name}": lambda h, name=name: shown(h.terminal("bash", "-lic", SHOW, **{name: "1"})) for name in AGENT_NAMES},
    "a login shell over ssh without a terminal": lambda h: shown(h.piped("bash", "-lc", SHOW)),
}


def held(env):
    return {name: env[name] for name in [*VALUES, "BASH_ENV"] if name in env}


def generate(setup):
    home = tempfile.mkdtemp(prefix="writer.")
    source, wanted = os.path.join(home, "source"), os.path.join(home, "wanted.json")
    with open(source, "w") as f:
        f.write(f"#!{shutil.which('python3')}\nimport json, time\nprint(json.dumps({VALUES!r}), flush=True)\ntime.sleep(60)\n")
    os.chmod(source, 0o755)
    with open(wanted, "w") as f:
        f.write("{}")
    env_sh = os.path.join(home, ".config/dotfiles/env.sh")
    writer = subprocess.Popen([*setup["writer"], source, "false", wanted, "file-only"], env={"HOME": home, "PATH": PATH}, stderr=subprocess.DEVNULL)
    try:
        for _ in range(200):
            if os.path.exists(env_sh):
                with open(env_sh) as f:
                    text = f.read()
                if "NODE_AUTH_TOKEN" in text:
                    return text
            time.sleep(0.1)
    finally:
        writer.terminate()
        writer.wait()
    sys.exit("the session env writer wrote no env.sh with the fixture values")


def main():
    with open(sys.argv[1]) as f:
        setup = json.load(f)
    env_sh = generate(setup)
    failures = []

    def expect(what, ok):
        print("ok  " if ok else "FAIL", what)
        if not ok:
            failures.append(what)

    for switched in (False, True):
        state = "on" if switched else "off"
        for who, shells in (("the owner", OWNER), ("agent", AGENT)):
            for name, run in shells.items():
                home = Home(setup, env_sh, switched)
                got = held(run(home))
                if switched and who == "agent":
                    expect(f"switch {state}: {name} has no value and no BASH_ENV", got == {})
                else:
                    expect(f"switch {state}: {name} has every value", {k: v for k, v in got.items() if k != "BASH_ENV"} == VALUES)
                    if "Orca holds" not in name:
                        expect(f"switch {state}: {name} has BASH_ENV", got.get("BASH_ENV") == home.env_sh)

        got = Home(setup, env_sh, switched).terminal("bash", "-lic", """claude 'two  words' '' '*' -u -- --x=1 $'new\\nline'; echo "[$?]" """)
        expect(f"switch {state}: claude typed in a terminal gets its arguments unchanged", shown(got) == ["two  words", "", "*", "-u", "--", "--x=1", "new\nline"])
        expect(f"switch {state}: claude typed in a terminal keeps its exit code", "[37]" in got)

    bare = subprocess.run(["bash", "-euc", 'echo "$FIXTURE_TOKEN"'], env={"PATH": PATH, "BASH_ENV": Home(setup, env_sh, False).env_sh},
                          stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=30)
    expect("switch off: bash -eu without HOME has every value", (bare.returncode, bare.stdout, bare.stderr) == (0, "SENTINEL-one\n", ""))

    home = Home(setup, env_sh, True)
    kept = home.tool('FIXTURE_TOKEN=named bash -lc \'echo "<$FIXTURE_TOKEN>"\'; echo "[${FIXTURE_TOKEN-gone}]"', **CLAUDE).split()
    expect("switch on: a value an agent names reaches a login shell and ends with the command", kept == ["<named>", "[gone]"])

    kept = home.terminal("bash", "-lic", 'echo "<$FIXTURE_TOKEN>"', FIXTURE_TOKEN="named", **CLAUDE)
    expect("switch on: a value an agent names reaches a login shell in a terminal", "<named>" in kept)

    kept = held(shown(home.piped("bash", "-lc", SHOW, **VALUES, **CLAUDE)))
    expect("switch on: an agent's shell without BASH_ENV keeps the values it inherited", kept == VALUES)

    for switched in (False, True):
        home, without = Home(setup, env_sh, switched), Home(setup, ":\n", switched)
        for flags in ("-c", "-ec", "-uc", "-euc", "-lc", "-elc"):
            for who, marks in (("an agent", CLAUDE), ("the owner", {})):
                got, want = (subprocess.run(["bash", flags, f"true; {STATE}" if "l" in flags else STATE], env=h.base({"BASH_ENV": h.env_sh, **marks}), stdin=subprocess.DEVNULL,
                                            capture_output=True, text=True, timeout=30) for h in (home, without))
                expect(f"switch {'on' if switched else 'off'}: env.sh changes no status or option of bash {flags} from {who}",
                       (got.returncode, got.stdout, got.stderr) == (7, want.stdout, want.stderr) and want.stdout.count("\n") == 1)

    home = Home(setup, env_sh, True)
    for flags, traced in (("-x", "+ : still 42"), ("-v", ": still $((40 + 2))"), ("-eux", "+ : still 42")):
        for who, marks in (("an agent", CLAUDE), ("the owner", {})):
            out = home.piped("bash", flags, "-c", "echo ran\n: still $((40 + 2))", BASH_ENV=home.env_sh, **marks)
            expect(f"switch on: bash {flags} from {who} prints no value", "SENTINEL" not in out)
            expect(f"switch on: bash {flags} from {who} runs and stays traced", "ran" in out.splitlines() and traced in out)

    os.remove(home.switch)
    expect("the switch file removed: Orca's capture has every value again", held(home.orca(**PROBE)) == home.loaded())

    if failures:
        sys.exit(f"{len(failures)} failed")


main()

import json
import os
import sqlite3
import subprocess
import sys
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

program, receiver, defaults = sys.argv[1], sys.argv[2], json.loads(Path(sys.argv[3]).read_text())
base = Path.cwd()
home = base / "source"
root = base / "copies"
received = base / "received"
base.joinpath("bin").mkdir()
ssh = base / "bin/ssh"
ssh.write_text(
    f"""#!{sys.executable}
import json, os, sys
arguments = sys.argv[1:]
while arguments[0] == "-o":
    arguments = arguments[2:]
if os.path.exists({str(base / "offline")!r}):
    sys.exit(255)
if os.path.exists({str(base / "false-names")!r}):
    for parent, names in json.load(open({str(base / "false-names")!r})).items():
        if f" find {{parent}} " in arguments[-1]:
            sys.stdout.write("".join(name + chr(0) for name in names))
            sys.exit(0)
os.environ["HOME"] = {str(home)!r}
os.environ.pop("XDG_RUNTIME_DIR", None)
os.chdir({str(home)!r})
os.execvp("sh", ["sh", "-c", " ".join(arguments[1:])])
"""
)
ssh.chmod(0o755)
identity = {f"GIT_{role}_{field}": "test@example.invalid" for role in ("AUTHOR", "COMMITTER") for field in ("NAME", "EMAIL")}
environment = {**os.environ, **identity, "PATH": f"{base}/bin:{os.environ['PATH']}", "HOME": str(base)}

received.touch()
server = subprocess.Popen([sys.executable, receiver, str(received)])
port = received.with_suffix(".port")
while not (port.exists() and port.read_text()):
    time.sleep(0.05)

settings = {
    **defaults,
    "name": "box",
    "server": "box",
    "folder": str(root),
    "minFreeGb": 0,
    "warnFreeGb": 0,
    "alarmUrl": f"http://127.0.0.1:{port.read_text()}",
    "databases": ["app/state.db"],
    "parts": [{"path": "app"}, {"path": str(home / "health")}],
    "each": ["spaces"],
    "repos": ["repos"],
    "health": {"path": str(home / "health/disk.json"), "maxAgeHours": 48, "known": {"pending": 7, "uncorrectable": 7}},
}


def run(command, **changes):
    file = base / "settings.json"
    file.write_text(json.dumps({**settings, **changes}))
    return subprocess.run([sys.executable, program, command, str(file)], env=environment, capture_output=True, text=True, check=False)


def expect(what, seen, wanted):
    if seen != wanted:
        server.kill()
        sys.exit(f"FAIL {what}: saw {seen!r}, wanted {wanted!r}")
    print("ok", what)


def put(path, text):
    file = home / path
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(text)
    return file


def disk(**changes):
    report = {"time": time.time(), "passed": True, "pending": 7, "uncorrectable": 7, "reallocated": 0, "reported": 0}
    put("health/disk.json", json.dumps({**report, **changes}))


def firing(**changes):
    already = len(received.read_text().splitlines())
    outcome = run("watch", **changes)
    expect("the watch runs", (outcome.returncode, outcome.stderr), (0, ""))
    alerts = [alert for line in received.read_text().splitlines()[already:] for alert in json.loads(line)]
    return sorted(
        alert["labels"]["alertname"] + ("" if datetime.fromisoformat(alert["endsAt"]) > datetime.now(timezone.utc) else " over")
        for alert in alerts
    )


def git(*arguments):
    subprocess.run(["git", *arguments], env=environment, check=True, capture_output=True)


put("app/notes", "remember")
put("app/auth.json", "secret")
put("spaces/one/edit", "unsaved")
put("spaces/one/node_modules/big", "rebuilt")
put("repos/plain/file", "no git here")
disk()
with sqlite3.connect(home / "app/state.db") as database:
    database.execute("pragma journal_mode=wal")
    database.execute("create table facts (value)")
    database.execute("insert into facts values (42)")
database.close()
git("init", "-q", "--bare", str(base / "origin"))
git("clone", "-q", str(base / "origin"), str(home / "repos/tool"))
git("-C", str(home / "repos/tool"), "commit", "-q", "--allow-empty", "-m", "pushed")
git("-C", str(home / "repos/tool"), "push", "-q", "origin", "HEAD")
git("-C", str(home / "repos/tool"), "commit", "-q", "--allow-empty", "-m", "only here")

expect("a machine that was never copied has no alarm yet", firing(), [])
outcome = run("copy")
expect("the first copy is good", outcome.returncode, 0)
latest = root / "latest"
copied = sorted((str(p.relative_to(latest.resolve())) for p in latest.resolve().rglob("*") if p.is_file() and "repos/tool" not in str(p)), key=lambda path: (path.endswith("disk.json"), path))
expect("it holds the files without sign-ins and rebuilt folders", copied, ["app/notes", "databases/app/state.db", "repos/plain/file", "spaces/one/edit", str(home / "health/disk.json")[1:]])
with sqlite3.connect(latest / "databases/app/state.db") as database:
    expect("the database has its row", database.execute("select value from facts").fetchall(), [(42,)])
expect("the unpushed commit is bundled", (latest / "unpushed/repos/tool.bundle").is_file(), True)
expect("nothing is sent while all is well", firing(), [])

time.sleep(1)
expect("the second copy is good", run("copy").returncode, 0)
expect("an unchanged file is stored once", (latest / "app/notes").stat().st_nlink, 2)
complete = sorted(p.name for p in root.glob("20*"))
expect("both copies stay", len(complete), 2)

first = root / complete[0]
time.sleep(1)
(home / "app/notes").unlink()
expect("a copy after a deletion is good", run("copy").returncode, 0)
expect("the deleted file is gone from the new copy only", ((latest / "app/notes").exists(), (first / "app/notes").read_text()), (False, "remember"))

(base / "offline").touch()
expect("a machine that does not answer fails the copy", run("copy").returncode, 1)
expect("a failed copy alarms", firing(), ["MachineCopyFailed"])
(base / "offline").unlink()
time.sleep(1)
expect("the next copy is good", run("copy").returncode, 0)
expect("it clears the alarm", firing(), ["MachineCopyFailed over"])

good = json.loads((root / "result.json").read_text())
before = (root / "result.json").read_text()
(root / "result.json").write_text(json.dumps({**good, "good": (datetime.now(timezone.utc) - timedelta(hours=31)).isoformat()}))
expect("a copy older than 30 hours alarms", firing(), ["MachineCopyOld"])
(root / "result.json").write_text(json.dumps({**good, "unreadable": ["app: Input/output error (5)"]}))
expect("an unreadable file alarms", firing(), ["MachineCopyOld over", "MachineCopyUnreadable"])
(root / "result.json").write_text(before)
expect("little free space alarms", firing(warnFreeGb=10**9), ["MachineCopySpace", "MachineCopyUnreadable over"])
expect("enough space clears it", firing(), ["MachineCopySpace over"])
expect("too little space stops the copy", run("copy", minFreeGb=10**9).returncode, 1)
expect("and alarms", firing(), ["MachineCopyFailed"])

for what, change, wanted in (
    ("more unreadable sectors than known alarm", {"pending": 8}, ["MachineDiskWorse"]),
    ("a replaced sector alarms", {"reallocated": 1}, ["MachineDiskWorse"]),
    ("a reported read error alarms", {"reported": 1}, ["MachineDiskWorse"]),
    ("a disk that calls itself unhealthy alarms", {"passed": False}, ["MachineDiskWorse"]),
    ("old health numbers alarm", {"time": time.time() - 49 * 3600}, ["MachineDiskUnwatched"]),
    ("the known state is silent", {}, []),
):
    disk(**change)
    time.sleep(1)
    run("copy")
    expect(what, [name for name in firing() if not name.endswith(" over")], wanted)

(home / "health/disk.json").unlink()
time.sleep(1)
expect("a copy without health numbers is good", run("copy").returncode, 0)
expect("but alarms", firing(), ["MachineDiskUnwatched"])

broken = home / "app/state.db"
for file in broken.parent.glob("state.db-*"):
    file.unlink()
broken.write_text("garbage")
kept = latest.resolve()
expect("a damaged database fails the copy", run("copy").returncode, 1)
expect("and leaves the last good copy in place", (latest.resolve(), (latest / "databases/app/state.db").stat().st_size > 100), (kept, True))

broken.unlink()
with sqlite3.connect(broken) as database:
    database.execute("create table facts (value)")
database.close()
disk()
tool = home / "repos/tool"
git("-C", str(tool), "branch", "build/kept")
time.sleep(1)
expect("a copy after the repair is good", run("copy").returncode, 0)
expect("a branch named like a rebuilt folder is copied", (latest / "repos/tool/.git/refs/heads/build/kept").is_file(), True)

odd = base / "odd/.git"
(odd / "HEAD/file").mkdir(parents=True)
(odd / "objects").mkdir()
source = Path(program).read_text().rsplit("sys.exit(main())", 1)[0]
parts = {"__name__": "parts"}
exec(compile(source, program, "exec"), parts)
expect("a copied repo of the wrong shape is a problem and no crash", "HEAD" in (parts["git_fault"](odd, "fsck") or ""), True)

marker = base / "marker"
git("-C", str(tool), "config", "core.fsmonitor", f"touch {marker}; false")
marker.unlink(missing_ok=True)
trace = base / "trace"
environment["GIT_TRACE"] = str(trace)
time.sleep(1)
expect("a copy of a repo with a command in its config is good", run("copy").returncode, 0)
expect("the command is copied but never runs", ("fsmonitor" in (latest / "repos/tool/.git/config").read_text(), marker.exists()), (True, False))
del environment["GIT_TRACE"]
expect("the bundle is restored without asking the copied repo for its refs", ("unbundle" in trace.read_text(), "for-each-ref" in trace.read_text()), (True, False))
git("-C", str(tool), "config", "--unset", "core.fsmonitor")

lost = tool / ".git/refs/tags/lost"
lost.write_text("1" * 40 + "\n")
time.sleep(1)
outcome = run("copy")
expect("a repo that misses a commit fails the copy", (outcome.returncode, "copied repo repos/tool" in (root / "result.json").read_text()), (1, True))
lost.unlink()

objects = tool / ".git/objects"
moved = base / "elsewhere"
outside = root / "elsewhere"
outside.mkdir()
objects.rename(moved)
(moved / "PLANTED").write_text("planted")
for what, link in (("a relative", "../../../../elsewhere"), ("an absolute", str(moved))):
    objects.unlink(missing_ok=True)
    objects.symlink_to(link)
    time.sleep(1)
    outcome = run("copy")
    expect(f"{what} link out of the copy fails it", (outcome.returncode, "leads out of the copy" in outcome.stdout), (1, True))
    expect(f"nothing is written through {what} link", list(outside.iterdir()), [])
objects.unlink()
(moved / "PLANTED").unlink()
moved.rename(objects)
time.sleep(1)
expect("the copy is good again without the link", run("copy").returncode, 0)

time.sleep(1)
expect("a copy with absolute repos is good", run("copy", repos=[str(home / "repos")]).returncode, 0)
expect("its bundle is inside the copy", (latest / "unpushed" / str(tool)[1:]).with_name("tool.bundle").is_file(), True)
expect("and not beside the source", (home / "repos/tool.bundle").exists(), False)
lost.write_text("1" * 40 + "\n")
time.sleep(1)
outcome = run("copy", repos=[str(home / "repos")])
expect("a broken repo at an absolute path fails the copy", (outcome.returncode, f"copied repo {str(tool)[1:]}:" in (root / "result.json").read_text()), (1, True))
lost.unlink()
time.sleep(1)
expect("the copy is good once more", run("copy").returncode, 0)
firing()

mine = base / "mine"
all_pushed = ("-C", str(tool), "update-ref", "refs/remotes/origin/all", "refs/heads/" + subprocess.run(["git", "-C", str(tool), "branch", "--show-current"], capture_output=True, text=True, check=True).stdout.strip())
none_pushed = ("-C", str(tool), "update-ref", "-d", "refs/remotes/origin/all")
whole_home = [{"path": "."}]
sound = broken.read_bytes()


def after_a_failed_run(**changes):
    broken.write_text("garbage")
    git(*all_pushed)
    time.sleep(1)
    expect("a run that leaves its folder behind fails", run("copy", **changes).returncode, 1)
    broken.write_bytes(sound)
    git(*none_pushed)
    time.sleep(1)
    return run("copy", **changes)


def link(path, target):
    place = home / path
    place.parent.mkdir(parents=True, exist_ok=True)
    place.symlink_to(target)
    return place


def owned(path):
    file = mine / path
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text("mine")
    return file


strange = home / "repos/x\n.."
strange.mkdir()
put("stray", "in no part")
theirs = link("unpushed", mine)
bundle = owned("repos/tool.bundle")
outcome = after_a_failed_run()
expect("a folder name with a line end brings nothing else in", (outcome.returncode, (latest / "stray").exists(), (latest / "unpushed").is_symlink(), (latest / "repos/x\n..").is_dir()), (0, False, False, True))
expect("and no bundle is written outside", bundle.read_bytes(), b"mine")
strange.rmdir()
spaced = home / "spaces/x\n.."
spaced.mkdir()
outcome = after_a_failed_run()
expect("nor does one in each", (outcome.returncode, (latest / "stray").exists(), (latest / "app/auth.json").exists(), (latest / "spaces/x\n..").is_dir(), bundle.read_bytes()), (0, False, False, True, b"mine"))
spaced.rmdir()

outcome = after_a_failed_run(parts=whole_home)
expect("a linked folder for bundles fails the copy", (outcome.returncode, "unpushed commits of repos/tool: a symbolic link" in outcome.stdout), (1, True))
expect("and the bundle outside stays", bundle.read_bytes(), b"mine")
time.sleep(1)
expect("the next copy is whole without the link", (run("copy", parts=whole_home).returncode, (latest / "unpushed").is_symlink(), (latest / "unpushed/repos/tool.bundle").is_file()), (0, False, True))
expect("the folder behind the link is untouched", sorted(str(path.relative_to(mine)) for path in mine.rglob("*")), ["repos", "repos/tool.bundle"])
theirs.unlink()

theirs = link("databases/app", mine)
owned_database = owned("state.db")
outcome = after_a_failed_run(parts=whole_home)
expect("a linked folder for databases fails the copy", (outcome.returncode, "database app/state.db: a symbolic link" in outcome.stdout), (1, True))
expect("and the database outside stays", owned_database.read_bytes(), b"mine")
time.sleep(1)
expect("the next copy holds the database", (run("copy", parts=whole_home).returncode, (latest / "databases/app").is_symlink(), (latest / "databases/app/state.db").read_bytes()[:6]), (0, False, b"SQLite"))
theirs.unlink()

for what, path in (("database", "databases/app/state.db.new"), ("bundle", "unpushed/repos/tool.bundle.new")):
    victim = owned("any-file")
    theirs = link(path, victim)
    outcome = after_a_failed_run(parts=whole_home)
    expect(f"a link named like an unfinished {what} is not followed", (outcome.returncode, victim.read_bytes()), (0, b"mine"))
    time.sleep(1)
    broken.write_text("garbage")
    run("copy", parts=whole_home)
    time.sleep(1)
    run("copy", parts=whole_home)
    expect(f"nor is it when the dump fails next to an unfinished {what}", victim.read_bytes(), b"mine")
    broken.write_bytes(sound)
    theirs.unlink()

elsewhere = base / "elsewhere.db"
elsewhere.write_bytes(sound)
theirs = link("databases/app/state.db", elsewhere)
time.sleep(1)
outcome = run("copy", parts=whole_home)
expect("a link in the place of a copied database fails the copy", (outcome.returncode, "took its place" in (root / "result.json").read_text()), (1, True))
theirs.unlink()

taken = root / "taken"
taken.mkdir()
(taken / "file").write_text("mine")
(base / "taken").mkdir()
(base / "taken/file").write_text("from the other machine")
false_names = base / "false-names"
for parent in ("repos", "spaces"):
    for name in ("../../taken", "..", ".", "tool/.git", "/taken"):
        false_names.write_text(json.dumps({parent: [name]}))
        time.sleep(1)
        outcome = run("copy")
        expect(f"the false folder name {name} in {parent} stops the copy", (outcome.returncode, "is no folder name" in outcome.stdout), (1, True))
        expect("and the folder outside stays", [(file.name, file.read_text()) for file in taken.iterdir()], [("file", "mine")])
false_names.unlink()

job = parts["Copy"](settings)
for what, write in (("files", lambda: job.files("repos/../../taken")), ("a database", lambda: job.database("../../taken/state.db")), ("a bundle", lambda: job.fresh_file("repo", job.new / "unpushed/../../taken/tool.bundle"))):
    try:
        write()
        refused = False
    except parts["CopyStopped"]:
        refused = True
    expect(f"the writer of {what} refuses a target outside by itself", (refused, [file.name for file in taken.iterdir()]), (True, ["file"]))

for key, value in (("repos", ["app/../repos"]), ("each", ["../source/spaces"]), ("databases", ["app/../app/state.db"]), ("parts", [{"path": "../source/app"}])):
    time.sleep(1)
    outcome = run("copy", **{key: value})
    expect(f"a path that leads up in {key} is refused", (outcome.returncode, "holds .." in outcome.stdout), (1, True))
expect("nothing stands beside the copies", (root / "source").exists(), False)
time.sleep(1)
expect("the copy is good in the end", run("copy").returncode, 0)
firing()

lock = subprocess.Popen(["flock", str(root / "lock"), "sleep", "60"])
time.sleep(0.5)
before = (root / "result.json").read_text()
busy = run("copy")
expect("a second copy fails so that it is tried again", (busy.returncode, busy.stderr, (root / "result.json").read_text()), (1, "another copy is running\n", before))
(root / "result.json").write_text(json.dumps({**json.loads(before), "good": (datetime.now(timezone.utc) - timedelta(hours=40)).isoformat()}))
expect("the watch alarms while a copy hangs", firing(), ["MachineCopyOld"])
lock.kill()
server.kill()

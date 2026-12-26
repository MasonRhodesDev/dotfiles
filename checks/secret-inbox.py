import contextlib
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor

INBOX, ASK = sys.argv[1:]
OTHER_ENTRY = {"TCP": {"443": {"HTTPS": True}},
               "Web": {"box.example.invalid:443": {"Handlers": {"/": {"Proxy": "http://127.0.0.1:9999"}}}}}
ALLOWED_CALLS = {"status --peers=false --json", "serve status --json"}
failures = []


def expect(what, ok, said=""):
    if not ok:
        failures.append(f"{what}: {said}")


def until(true):
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        if true():
            return True
        time.sleep(0.05)
    return False


class Machine:
    def __init__(self, home, port, **state):
        self.port = port
        self.home, self.fake = home, os.path.join(home, "tailscale")
        os.makedirs(self.fake)
        conf = os.path.join(home, ".config/infisical")
        os.makedirs(conf)
        self.token = os.path.join(conf, "inbox.token")
        self.creds = os.path.join(home, "creds")
        os.makedirs(os.path.join(self.creds, "infisical"))
        for name in ("inbox-client-id", "inbox-client-secret"):
            self.write(os.path.join(self.creds, "infisical", name), "fixture")
        self.write(os.path.join(conf, "machine.env"), "")
        self.write(os.path.join(conf, "project.json"), json.dumps({"projectId": "p", "environment": "e", "path": "/"}))
        self.state(**{"serve": OTHER_ENTRY} | state)
        self.env = {"HOME": home, "PATH": os.environ["PATH"], "USER": "fixture", "INBOX_PORT": port,
                    "FAKE_TAILSCALE": self.fake, "DOTFILES_CREDENTIALS_DIRECTORY": self.creds}

    def write(self, path, text):
        with open(path, "w") as f:
            f.write(text)

    def state(self, **state):
        for name, value in state.items():
            self.write(os.path.join(self.fake, name + ".json"), json.dumps(value))

    def read(self, name):
        try:
            with open(os.path.join(self.fake, name)) as f:
                return f.read()
        except FileNotFoundError:
            return ""

    def ask(self):
        return subprocess.run([sys.executable, "-I", ASK, "FIXTURE_KEY", "a note"], env=self.env, capture_output=True, text=True)

    def fetch(self, path, headers, data=None):
        request = urllib.request.Request(f"http://127.0.0.1:{self.port}{path}", headers=headers, data=data)
        try:
            with urllib.request.urlopen(request, timeout=30) as r:
                return r.status
        except urllib.error.HTTPError as e:
            return e.code

    def start(self):
        self.log = open(os.path.join(self.home, "log"), "w+")
        self.inbox = subprocess.Popen([sys.executable, "-I", INBOX], env=self.env, stderr=self.log)
        return self.inbox

    def logged(self):
        with open(os.path.join(self.home, "log")) as f:
            return f.read()


@contextlib.contextmanager
def machine(what, port, allowed_login=None, **state):
    home = tempfile.mkdtemp()
    box = Machine(home, port, **state)
    if allowed_login:
        box.env["INBOX_ALLOWED_LOGIN"] = allowed_login
    box.start()
    try:
        expect(f"{what}: the inbox listens", until(lambda: os.path.exists(box.token)), box.logged())
        yield box
    finally:
        box.inbox.send_signal(signal.SIGTERM)
        try:
            box.inbox.wait(20)
        except subprocess.TimeoutExpired:
            box.inbox.kill()
            expect(f"{what}: the inbox stops on SIGTERM", False)
        expect(f"{what}: the route goes away with the inbox", not box.read("route.json"))
        expect(f"{what}: no other serve entry changes", json.loads(box.read("serve.json")) == state.get("serve", OTHER_ENTRY))
        strange = set(box.read("calls").splitlines()) - ALLOWED_CALLS - {f"serve --https={port} http://127.0.0.1:{port}"}
        expect(f"{what}: tailscale is asked for nothing else", not strange, strange)
        shutil.rmtree(home)


def no_link(what, said, *reasons):
    expect(f"{what}: infisical-ask fails", said.returncode == 1, said)
    expect(f"{what}: infisical-ask prints no link", "/r/" not in said.stdout + said.stderr, said)
    expect(f"{what}: infisical-ask names the web app", "Infisical web app" in said.stderr, said)
    for reason in reasons:
        expect(f"{what}: infisical-ask says {reason!r}", reason in said.stderr, said)


def operator(port):
    with machine("operator", port) as box:
        expect("the route comes up with the inbox", until(lambda: box.read("route.json")), box.logged())
        said = box.ask()
        link = re.search(rf"^https://box\.example\.invalid:{port}(/r/[\w-]+)$", said.stdout, re.M)
        expect("infisical-ask prints the link of the route", link, said)
        if link:
            expect("the owner opens the form", box.fetch(link[1], {"Tailscale-User-Login": "fixture-owner"}) == 200)
            expect("another login does not open the form", box.fetch(link[1], {"Tailscale-User-Login": "someone-else"}) == 403)
            expect("a node with no login does not open the form", box.fetch(link[1], {}) == 403)
        with open(box.token) as f:
            bearer = {"Authorization": "Bearer " + f.read()}
        body = json.dumps({"key": "FIXTURE_KEY"}).encode()
        expect("this machine opens requests", box.fetch("/api/requests", bearer, body) == 200)
        for proxied in ({"X-Forwarded-For": "192.0.2.1"}, {"X-Forwarded-Host": ""}):
            expect(f"a request that came over the route cannot use the API {proxied}",
                   box.fetch("/api/requests", bearer | proxied, body) == 403)
        box.state(node={"UserID": 1, "DNSName": "box.other.example.invalid."})
        said = box.ask()
        expect("a move to another tailnet moves the route and the link", f"https://box.other.example.invalid:{port}/r/" in said.stdout, said)
        box.state(state="Stopped")
        no_link("tailscale stopped", box.ask(), "not connected")
        expect("tailscale stopped: the route is withdrawn", not box.read("route.json"))


def not_operator(port):
    with machine("not the operator", port, mode="refused") as box:
        no_link("not the operator", box.ask(), "sudo tailscale set --operator=fixture", "dotfiles.nixos.tailscale.ownerIsOperator")
        expect("not the operator: the inbox keeps running", box.inbox.poll() is None)
        box.state(mode="allowed")
        expect("the route comes up once the operator is set", "/r/" in box.ask().stdout)


def https_off(port):
    with machine("HTTPS off", port, mode="https-off") as box:
        no_link("HTTPS off", box.ask(), "https://login.example.invalid/f/serve")


def port_taken(port):
    taken = {"TCP": {port: {"HTTPS": True}},
             "Web": {f"box.example.invalid:{port}": {"Handlers": {"/": {"Proxy": "http://127.0.0.1:9999"}}}}}
    with machine("port taken", port, serve=taken) as box:
        no_link("port taken", box.ask(), "listener already exists")


def funnel(port):
    with machine("Funnel", port, serve=OTHER_ENTRY | {"AllowFunnel": {f"box.example.invalid:{port}": True}}) as box:
        no_link("Funnel", box.ask(), "Funnel is on")
        expect("Funnel: the form is not published", f"--https={port}" not in box.read("calls"), box.read("calls"))


TAGGED = {"UserID": 2, "Tags": ["tag:fixture"], "DNSName": "box.example.invalid."}


def tagged_node(port):
    with machine("tagged", port, node=TAGGED) as box:
        no_link("tagged", box.ask(), "private.secretInbox.allowedLogin")
        expect("tagged: the form is not published", f"--https={port}" not in box.read("calls"), box.read("calls"))


def tagged_with_login(port):
    with machine("tagged with a login", port, allowed_login="phone-login", node=TAGGED) as box:
        link = re.search(r"/r/[\w-]+", box.ask().stdout)
        expect("tagged with a login: infisical-ask prints a link", link)
        if link:
            expect("tagged with a login: that login opens the form", box.fetch(link[0], {"Tailscale-User-Login": "phone-login"}) == 200)
            expect("tagged with a login: the tag's own login does not", box.fetch(link[0], {"Tailscale-User-Login": "tagged-devices"}) == 403)


def inert(port):
    for missing in ("creds/infisical/inbox-client-secret", ".config/infisical/project.json", ".config/infisical/machine.env"):
        with tempfile.TemporaryDirectory() as home:
            box = Machine(home, port)
            os.remove(os.path.join(home, missing))
            expect(f"without {missing} the inbox exits cleanly", box.start().wait(20) == 0, box.logged())
            expect(f"without {missing} the inbox never runs tailscale", not box.read("calls"), box.read("calls"))


SCENARIOS = [operator, not_operator, https_off, port_taken, funnel, tagged_node, tagged_with_login, inert]
with ThreadPoolExecutor(4) as pool:
    for done in [pool.submit(scenario, str(18470 + n)) for n, scenario in enumerate(SCENARIOS)]:
        done.result()
print("\n".join("FAIL " + f for f in failures) or "ok")
sys.exit(bool(failures))

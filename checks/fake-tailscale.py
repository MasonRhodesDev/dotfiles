import json
import os
import signal
import sys
import time

STATE = os.environ["FAKE_TAILSCALE"]
ROUTE = os.path.join(STATE, "route.json")


def given(name, default):
    try:
        with open(os.path.join(STATE, name)) as f:
            return json.load(f)
    except FileNotFoundError:
        return default


def main(args):
    with open(os.path.join(STATE, "calls"), "a") as f:
        f.write(" ".join(args) + "\n")
    node = given("node.json", {"UserID": 1, "DNSName": "box.example.invalid."})
    if args == ["status", "--peers=false", "--json"]:
        print(json.dumps({"BackendState": given("state.json", "Running"), "Self": node,
                          "User": {"1": {"LoginName": "fixture-owner"}, "2": {"LoginName": "tagged-devices"}}}))
        return 0
    if args == ["serve", "status", "--json"]:
        config = given("serve.json", {})
        route = given("route.json", None)
        if route:
            config["Foreground"] = {"session": route}
        print(json.dumps(config or None))
        return 0
    if len(args) != 3 or args[0] != "serve" or not args[1].startswith("--https="):
        print("the fake tailscale does not know: " + " ".join(args), file=sys.stderr)
        return 2
    port, target = args[1].removeprefix("--https="), args[2]
    mode = given("mode.json", "allowed")
    if mode == "refused":
        print("Access denied: serve config denied\n\nUse 'sudo tailscale serve'.", file=sys.stderr)
        return 1
    if port in given("serve.json", {}).get("TCP", {}) or os.path.exists(ROUTE):
        print(f"listener already exists for port {port}", file=sys.stderr)
        return 1
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    if mode == "https-off":
        print("Serve is not enabled on your tailnet.\nTo enable, visit:\n\n  https://login.example.invalid/f/serve", flush=True)
        time.sleep(600)
    address = node["DNSName"].rstrip(".") + ":" + port
    try:
        with open(ROUTE + ".tmp", "w") as f:
            json.dump({"TCP": {port: {"HTTPS": True}}, "Web": {address: {"Handlers": {"/": {"Proxy": target}}}}}, f)
        os.replace(ROUTE + ".tmp", ROUTE)
        time.sleep(600)
    finally:
        os.path.exists(ROUTE) and os.remove(ROUTE)


sys.exit(main(sys.argv[1:]))

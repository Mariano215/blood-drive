#!/usr/bin/env python3
"""Tests the Claude Code plugin in plugins/blood-drive. It uses copies in a temporary folder, so it starts no installed Blood Drive, and
a Claude setup of its own. It calls no model. Run ./plugin_test.py [TEST...]"""
import json, os, shutil, subprocess, sys, tempfile

wanted = sys.argv[1:]
from control_test import Server, tool

here = os.path.dirname(os.path.abspath(__file__))
PLACES = ("Applications/Blood Drive.app/Contents/Helpers/blood-drive", "Applications/Blood Drive/blood-drive", ".local/bin/blood-drive")
OLD = "#!/bin/sh\necho 'usage: blood-drive' >&2\nexit 2\n"


def copy(root):
    """The marketplace, with a start.sh that looks for apps only under `root`."""
    shutil.copytree(here + "/.claude-plugin", root + "/market/.claude-plugin")
    shutil.copytree(here + "/plugins", root + "/market/plugins")
    script = root + "/market/plugins/blood-drive/start.sh"
    text = open(script).read()
    assert text.count('"/Applications/') == 2
    open(script, "w").write(text.replace('"/Applications/', f'"{root}/Applications/'))
    return script


def put(root, place, text):
    path = f"{root}/{place}"
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "w").write(text)
    os.chmod(path, 0o755)


def talk(root, script, *messages):
    lines = "".join(json.dumps({"jsonrpc": "2.0", **m}, separators=(",", ":")) + "\n" for m in messages)
    r = subprocess.run([script], input=lines, env={"PATH": "/usr/bin:/bin", "HOME": root}, capture_output=True, text=True, timeout=20)
    return [json.loads(x) for x in r.stdout.splitlines()], r.stderr


HELLO = {"id": 0, "method": "initialize", "params": {"protocolVersion": "2025-11-25", "capabilities": {}, "clientInfo": {"name": "claude-code", "version": "1"}}}
READY, LIST = {"method": "notifications/initialized"}, {"id": 1, "method": "tools/list"}


def test_a_missing_or_old_app_is_explained(root):
    script = copy(root)
    for old in (False, True):
        if old:
            for place in PLACES:
                put(root, place, OLD)
        # Claude Code asks this first, and waits for the answer.
        out, err = talk(root, script, {"id": "probe-1", "method": "server/discover", "params": {}})
        assert [r["id"] for r in out] == ["probe-1"] and out[0]["error"]["code"] == -32601, out
        out, err = talk(root, script, HELLO, READY, LIST, {"id": 2, "method": "tools/call", "params": {"name": "blood_drive_is_missing", "arguments": {}}}, {"id": 3, "method": "ping2"})
        assert [r["id"] for r in out] == [0, 1, 2, 3], out
        said = (out[0]["result"]["instructions"], out[1]["result"]["tools"][0]["description"], out[2]["result"]["content"][0]["text"], err)
        assert all("releases/latest" in t and "too old" in t for t in said) and out[2]["result"]["isError"] and out[3]["error"]["code"] == -32601, out


def test_it_finds_each_place_in_order(root):
    script = copy(root)
    # From the last to the first, so each new one must win.
    for place in reversed(PLACES):
        put(root, place, f"#!/bin/sh\n[ \"$1\" = mcp ] || exit 2\nread -r line || exit 0\necho '\"{place}\"'\n")
        assert talk(root, script, HELLO)[0] == [place]
    # An old app does not hide a newer one.
    put(root, PLACES[0], OLD)
    assert talk(root, script, HELLO)[0] == [PLACES[1]]


def test_it_starts_the_real_connector(root):
    script, s = copy(root), Server()
    try:
        put(root, PLACES[0], f"#!/bin/sh\nexport BLOOD_DRIVE_DIR='{s.home}'\nexec '{tool}' \"$@\"\n")
        out, err = talk(root, script, HELLO, READY, LIST)
        assert len(out[1]["result"]["tools"]) == 9 and err == "", (out, err)
    finally:
        s.end()


def test_claude_code_installs_and_removes_it(root):
    claude = shutil.which("claude")
    if not claude:
        print("     skipped, because Claude Code is not here")
        return
    copy(root)
    # A home and a Claude setup of its own, so nothing changes for the user.
    env = {"PATH": os.environ["PATH"], "HOME": root, "CLAUDE_CONFIG_DIR": root + "/claude"}

    def run(*args, code=0):
        r = subprocess.run([claude, *args], env=env, cwd=root, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
        assert code is None or r.returncode == code, (args, r.stdout, r.stderr)
        return r.stdout + r.stderr
    run("plugin", "validate", "--strict", here)
    run("plugin", "validate", "--profile", "directory", here + "/plugins/blood-drive")
    run("plugin", "install", "blood-drive", "--marketplace", root + "/market")
    assert "blood-drive@blood-drive" in run("plugin", "list")
    seen = run("mcp", "list")
    assert "plugin:blood-drive:blood-drive" in seen and "Connected" in seen, seen
    run("plugin", "uninstall", "blood-drive")
    run("plugin", "marketplace", "remove", "blood-drive")
    assert "blood-drive@blood-drive" not in run("plugin", "list")


failed = 0
for name, test in [(n, f) for n, f in list(globals().items()) if n.startswith("test_") and (not wanted or n in wanted)]:
    root = os.path.realpath(tempfile.mkdtemp(prefix="bdp"))
    try:
        test(root)
        print(f"ok   {name}", flush=True)
    except Exception as e:
        failed += 1
        print(f"FAIL {name}: {type(e).__name__} {e}", flush=True)
    shutil.rmtree(root, ignore_errors=True)
sys.exit(failed > 0)

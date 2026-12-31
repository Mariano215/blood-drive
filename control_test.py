#!/usr/bin/env python3
"""Tests the background server through its socket. A fake Mac stands behind the server, so
this needs no permission and presses nothing. Run ./control_test.py [TEST...]"""
import json, os, re, shutil, signal, socket, stat, subprocess, sys, tempfile, time

here = os.path.dirname(os.path.abspath(__file__))
binary, tool = os.path.join(here, "build/fake_app"), os.path.join(here, "build/test-client")
# brain_test.py and this can run at the same time if one of them does not build: NO_BUILD=1.
for entry, out in () if os.environ.get("NO_BUILD") else (("fake_app.main", binary), ("client.main", tool)):
    subprocess.run([os.path.expanduser("~/.blood/bin/blood"), "build", entry, "-o", out],
                   cwd=here, check=True, stdout=subprocess.DEVNULL)


class Client:
    def __init__(self, path):
        self.s = socket.socket(socket.AF_UNIX)
        self.s.settimeout(10)
        self.s.connect(path)
        self.buffer = b""

    def raw(self, data):
        self.s.sendall(data)
        return self

    def send(self, id, op, **more):
        return self.raw(json.dumps({"id": id, "op": op, **more}).encode() + b"\n")

    def read(self):
        while b"\n" not in self.buffer:
            data = self.s.recv(1 << 20)
            if not data:
                return None
            self.buffer += data
        line, self.buffer = self.buffer.split(b"\n", 1)
        return json.loads(line)

    def ask(self, id, op, **more):
        return self.send(id, op, **more).read()

    def close(self):
        self.s.close()


class Server:
    def __init__(self, **env):
        self.dir = tempfile.mkdtemp(prefix="bd")
        self.home, self.log = self.dir + "/h", self.dir + "/log"
        self.path = self.home + "/control.sock"
        open(self.log, "w").close()
        self.env = {**os.environ, "BLOOD_DRIVE_DIR": self.home, "FAKE_LOG": self.log, "FAKE_APPS": os.path.realpath(self.dir), **env}
        self.start()

    def start(self):
        self.p = subprocess.Popen([binary], env=self.env)
        for _ in range(1000):
            try:
                Client(self.path).close()
                return
            except OSError:
                time.sleep(0.005)
        raise AssertionError("the server did not start")

    def client(self):
        return Client(self.path)

    def presses(self):
        return open(self.log).read().split()

    def end(self):
        self.p.kill()
        self.p.wait()
        shutil.rmtree(self.dir)


def press(c, id, *names):
    return c.send(id, "press", pid=1, names=list(names))


def test_basics(s):
    c = s.client()
    assert c.ask(7, "ping") == {"id": 7, "ok": True, "features": ["apps", "caller", "close", "everyday", "questions", "reports", "session", "submit", "search", "watch", "quit_idle"]}
    assert press(c, 8, "a", "b").read() == {"id": 8, "ok": True, "pressed": 2}
    assert s.presses() == ["a", "b"]
    r = c.ask(9, "list")
    assert r["id"] == 9 and r["ok"] and len(r["controls"]) == 100
    assert r["controls"][3] == {"depth": 3, "role": "AXButton", "name": "control 3"}
    assert stat.S_IMODE(os.stat(s.home).st_mode) == 0o700
    assert stat.S_IMODE(os.stat(s.path).st_mode) == 0o600


def test_a_start_without_arguments_reads_no_app(s):
    """As after a double-click. Only a run that names a file for the status, as run.sh does, lists the front window."""
    looks = s.log + ".looks"
    assert s.client().ask(1, "ping")["ok"]
    assert subprocess.run([binary], env=s.env).returncode == 3 and s.client().ask(2, "ping")["ok"]
    assert not os.path.exists(looks) and s.presses() == [] and not os.path.exists(s.log + ".apps")
    r = subprocess.run([binary], env={**s.env, "BLOOD_DRIVE_STATUS": s.dir + "/status"}, capture_output=True, text=True)
    assert "control 3" in r.stdout and open(s.dir + "/status").read() == "0\n" and open(looks).read() == "front\nlist\n", r


def test_failure_stops_the_run(s):
    r = press(s.client(), 1, "a", "missing", "b").read()
    assert (r["id"], r["ok"], r["pressed"], r["error"]["code"]) == (1, False, 1, "not_found"), r
    assert s.presses() == ["a"]


def test_bad_input(s):
    c = s.client()
    bad = [b"", b"nonsense", b"[]", b"null", b'{"op":"ping"}', b'{"id":-1,"op":"ping"}', b'{"id":"1","op":"ping"}',
           b'{"id":1.5,"op":"ping"}', b'{"id":1,"op":"ping"', b'{"id":1,"op":"ping"}x', b'{"id":1,"id":2,"op":"ping"}',
           b'{"id":1,"op":"ping","extra":1}', b'{"id":1,"op":"\xff"}', b"[" * 60000,
           b'{"id":1,"op":"dance"}', b'{"id":1,"op":"press","pid":1}', b'{"id":1,"op":"press","names":["a"]}',
           b'{"id":1,"op":"press","pid":1,"names":[]}', b'{"id":1,"op":"press","pid":0,"names":["a"]}',
           b'{"id":1,"op":"press","pid":4294967297,"names":["a"]}', b'{"id":1,"op":"press","pid":1,"names":"a"}',
           b'{"id":1,"op":"stop","pid":1}', b'{"id":1,"op":"list","names":["a"]}',
           json.dumps({"id": 1, "op": "press", "pid": 1, "names": ["a"] * 257}).encode()]
    for line in bad:
        r = c.raw(line + b"\n").read()
        assert r and not r["ok"] and r["error"]["code"] == "bad_request" and "id" in r, (line[:60], r)
    assert c.ask(2, "ping")["ok"]
    r = c.raw(b"x" * 70000).read()
    assert r["error"]["code"] == "too_large" and c.read() is None, r
    assert s.client().ask(3, "ping")["ok"] and s.presses() == []


def test_split_and_joined_lines(s):
    c = s.client()
    for byte in b'{"id":1,"op":"ping"}\n':
        c.raw(bytes([byte]))
    assert c.read()["id"] == 1
    c.raw(b'{"id":2,"op":"ping"}\n{"id":3,"op":"ping"}\n')
    assert [c.read()["id"], c.read()["id"]] == [2, 3]


def test_stop_cancels_a_long_queue(s):
    a, b = s.client(), s.client()
    press(a, 0, *["run"] * 200)
    for i in range(1, 1001):
        press(a, i, "queued")
    while len(s.presses()) < 3:
        time.sleep(0.005)
    start = time.perf_counter()
    r = b.ask(5, "stop")
    took = time.perf_counter() - start
    before = s.presses()
    assert r["ok"] and r["cancelled"] == 1000, r
    # One press takes 20 ms, and only the press in flight may finish.
    assert took < 0.05, took
    time.sleep(0.2)
    assert s.presses() == before and "queued" not in before
    replies = [a.read() for _ in range(1001)]
    assert sorted(r["id"] for r in replies) == list(range(1001))
    assert all(r["error"]["code"] == "stopped" for r in replies)
    assert next(r for r in replies if r["id"] == 0)["pressed"] == len(before)
    assert press(a, 2000, "after").read() == {"id": 2000, "ok": True, "pressed": 1}
    print(f"     stop took {took * 1000:.1f} ms", end="")


def test_requests_after_stop_on_the_same_line_run(s):
    c = s.client()
    lines = [{"id": 1, "op": "press", "pid": 1, "names": ["slow", "x"]}, {"id": 2, "op": "press", "pid": 1, "names": ["y"]},
             {"id": 3, "op": "stop"}, {"id": 4, "op": "press", "pid": 1, "names": ["z"]}]
    c.raw("".join(json.dumps(l) + "\n" for l in lines).encode())
    got = {}
    for _ in lines:
        r = c.read()
        got[r["id"]] = r
    assert got[3]["ok"] and got[4]["pressed"] == 1 and not got[1]["ok"] and not got[2]["ok"], got
    assert "x" not in s.presses() and "y" not in s.presses() and s.presses()[-1] == "z"


def test_stop_ends_a_list(s):
    a, b = s.client(), s.client()
    a.send(1, "list")
    time.sleep(0.05)
    start = time.perf_counter()
    assert b.ask(2, "stop")["ok"] and time.perf_counter() - start < 0.05
    assert a.read()["error"]["code"] == "stopped"


def test_stop_without_work_and_two_stops(s):
    a, b = s.client(), s.client()
    assert a.ask(1, "stop") == {"id": 1, "ok": True, "cancelled": 0}
    press(a, 2, "slow", "slow")
    time.sleep(0.1)
    b.send(3, "stop"), a.send(4, "stop")
    assert b.read()["ok"] and {a.read()["id"], a.read()["id"]} == {2, 4}
    assert s.presses() == ["slow"]


def test_stop_then_close_still_stops(s):
    a, b = s.client(), s.client()
    press(a, 1, *["run"] * 100)
    time.sleep(0.05)
    b.send(2, "stop").close()
    assert a.read()["error"]["code"] == "stopped"


def test_disconnect_leaves_nothing_queued(s):
    a, b = s.client(), s.client()
    press(a, 0, *["gone"] * 100)
    for i in range(200):
        press(a, i, "gone")
    time.sleep(0.05)
    a.close()
    start = time.perf_counter()
    assert press(b, 1, "mine").read()["ok"] and time.perf_counter() - start < 0.1
    count = len(s.presses())
    time.sleep(0.2)
    assert len(s.presses()) == count <= 6, count


def test_stalled_clients_block_nobody(s):
    lazy = s.client()
    lazy.s.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 1024)
    for i in range(1000):
        lazy.raw(b'{"id":1,"op":"dance"}\n' * 50)
    half = s.client().raw(b'{"id":1,"op":')
    start = time.perf_counter()
    assert press(s.client(), 1, "a").read()["ok"] and time.perf_counter() - start < 0.5
    assert half.raw(b'"ping"}\n').read()["ok"]


def test_many_idle_clients(s):
    idle = [s.client() for _ in range(100)]
    assert idle[-1].ask(1, "ping")["ok"] and s.client().ask(2, "ping")["ok"]


def test_a_full_queue_is_refused(s):
    c = s.client()
    press(c, 0, "slow", "slow")
    for i in range(1, 1200):
        press(c, i, "missing")
    codes = [c.read().get("error", {}).get("code") for _ in range(1200)]
    assert codes.count("busy") >= 100 and codes.count("not_found") >= 1000, (codes.count("busy"), len(codes))


def test_actions_run_one_at_a_time(s):
    clients = [s.client() for _ in range(8)]
    start = time.perf_counter()
    for i, c in enumerate(clients):
        press(c, i, f"{i}", f"{i}", f"{i}")
    assert all(c.read()["pressed"] == 3 for c in clients)
    done = s.presses()
    assert time.perf_counter() - start >= 24 * 0.02
    assert all(done[i] == done[i + 1] == done[i + 2] for i in range(0, 24, 3)), done


def test_one_instance_and_a_stale_socket(s):
    assert subprocess.run([binary], env=s.env).returncode == 3
    assert subprocess.run([binary, "serve"], env=s.env).returncode == 3
    assert s.client().ask(1, "ping")["ok"]
    s.p.send_signal(signal.SIGKILL)
    s.p.wait()
    assert os.path.exists(s.path)
    s.start()
    assert s.client().ask(2, "ping")["ok"]


def test_many_starts_at_once_give_one_server(s):
    s.p.kill(), s.p.wait()
    many = [subprocess.Popen([binary], env=s.env) for _ in range(10)]
    time.sleep(0.5)
    alive = [p for p in many if p.poll() is None]
    assert len(alive) == 1 and all(p.returncode == 3 for p in many if p not in alive)
    s.p = alive[0]
    assert s.client().ask(1, "ping")["ok"]


def test_an_open_folder_or_a_link_is_refused(s):
    s.p.kill(), s.p.wait()
    os.chmod(s.home, 0o755)
    r = subprocess.run([binary], env=s.env, capture_output=True, text=True, timeout=5)
    assert r.returncode == 1 and "permissions 700" in r.stderr, r
    os.chmod(s.home, 0o700)
    os.symlink(s.home, s.dir + "/link")
    r = subprocess.run([binary], env={**s.env, "BLOOD_DRIVE_DIR": s.dir + "/link"}, capture_output=True, timeout=5)
    assert r.returncode == 1


def test_quit(s):
    a, b = s.client(), s.client()
    press(a, 1, "slow", "x"), press(a, 2, "y")
    time.sleep(0.05)
    assert b.ask(3, "quit")["ok"]
    assert s.p.wait(timeout=2) == 0 and not os.path.exists(s.path) and s.presses() == ["slow"]


def test_quit_idle_waits_for_a_quiet_moment(s):
    a, b = s.client(), s.client()
    press(a, 1, "slow"), press(a, 2, "y")
    time.sleep(0.05)
    assert b.ask(3, "quit_idle")["error"]["code"] == "busy"
    # Nothing was canceled.
    assert a.read()["ok"] and a.read()["ok"] and s.presses() == ["slow", "y"]
    a.send(4, "task")
    assert a.ask(5, "ping")["ok"] and b.ask(6, "quit_idle")["error"]["code"] == "busy"
    a.close()
    assert b.ask(7, "ping")["ok"]
    end = time.time() + 2
    while not (r := b.ask(8, "quit_idle"))["ok"]:
        assert time.time() < end, r
    assert s.p.wait(timeout=2) == 0 and not os.path.exists(s.path)


def test_quit_idle_waits_for_a_question(s):
    def asks(s):
        a = press(s.client(), 1, "Send")
        time.sleep(0.2)
        assert s.client().ask(2, "quit_idle")["error"]["code"] == "busy"
        s.client().ask(3, "stop")
        assert a.read()["error"]["code"] == "stopped" and s.client().ask(4, "quit_idle")["ok"]
    with_env(asks, FAKE_ANSWER="wait")


def run(s, *args, **env):
    p = subprocess.run([tool, *args], env={**s.env, **env}, capture_output=True, text=True, timeout=15)
    return p.returncode, p.stdout, p.stderr


def test_the_client(s):
    assert run(s, "1", "press", "a", "b") == (0, "pressed a\npressed b\n", "")
    assert run(s, "1", "press", "a", "missing", "b") == (1, "pressed a\n", "No button has that name.\n")
    code, out, _ = run(s, "1")
    assert code == 0 and out.splitlines()[3] == "3 AXButton control 3" and len(out.splitlines()) == 100
    assert run(s, "abc")[0] == run(s, "1", "click", "a")[0] == run(s, "1", "press")[0] == 2
    assert run(s, "ping")[0] == 0 and run(s, "stop")[0] == 0 and run(s, "quit")[0] == 0
    s.p.wait(timeout=2)
    assert run(s, "ping")[0] == 1 and run(s, "stop")[0] == 0


def test_the_client_starts_the_app(s):
    assert s.client().ask(1, "quit")["ok"] and s.p.wait(timeout=2) == 0
    app = s.dir + "/Blood Drive.app"
    os.makedirs(app + "/Contents/MacOS")
    shutil.copy(binary, app + "/Contents/MacOS/fake")
    with open(app + "/Contents/Info.plist", "w") as f:
        f.write('<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key>'
                "<string>local.blood-drive-test</string><key>CFBundleExecutable</key><string>fake</string>"
                "<key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>")
    both = [subprocess.Popen([tool, "1", "press", "a"], env={**s.env, "BLOOD_DRIVE_APP": app}) for _ in range(2)]
    codes = [p.wait(timeout=15) for p in both]
    try:
        assert codes == [0, 0], codes
        assert run(s, "1", "press", "b")[0] == 0
    finally:
        assert run(s, "quit")[0] == 0
    code, _, err = run(s, "1", BLOOD_DRIVE_APP=s.dir + "/none.app")
    assert code == 70 and "did not start" in err


def with_answer(answer, test):
    s = Server(FAKE_ANSWER=answer)
    try:
        return test(s)
    finally:
        s.end()


def test_a_no_presses_nothing_at_all(s):
    r = press(s.client(), 1, "a", "Send", "b").read()
    assert (r["ok"], r["pressed"], r["error"]["code"]) == (False, 0, "declined"), r
    assert s.presses() == ["asked"]
    assert press(s.client(), 2, "a", "Sender").read()["ok"] and s.presses() == ["asked", "a", "Sender"]


def test_a_yes_presses_and_counts_once(s):
    def yes(s):
        c = s.client()
        assert press(c, 1, "a", "Delete", "Delete").read()["pressed"] == 3
        assert s.presses() == ["asked", "a", "Delete", "Delete"]
        assert press(c, 2, "Delete").read()["ok"] and s.presses()[4:] == ["asked", "Delete"]
    with_answer("yes", yes)


def test_calculator_keys_need_no_question(s):
    assert s.client().ask(1, "press", pid=2, names=["Clear", "All Clear", "Delete"])["pressed"] == 3
    assert "asked" not in s.presses()


def test_stop_ends_an_open_question(s):
    def wait(s):
        a, b = s.client(), s.client()
        press(a, 1, "Send"), press(a, 2, "x")
        while not s.presses():
            time.sleep(0.005)
        assert b.ask(3, "ping")["ok"] and b.ask(4, "usage")["ok"]
        start = time.perf_counter()
        assert b.ask(5, "stop") == {"id": 5, "ok": True, "cancelled": 1}
        took = time.perf_counter() - start
        assert took < 0.05, took
        assert {a.read()["error"]["code"], a.read()["error"]["code"]} == {"stopped"}
        # A client that leaves takes its question along.
        c = s.client()
        press(c, 6, "Send")
        while len(s.presses()) < 2:
            time.sleep(0.005)
        c.close()
        assert press(b, 7, "y").read()["ok"] and s.presses() == ["asked", "asked", "y"]
        print(f"     stop took {took * 1000:.1f} ms", end="")
    with_answer("wait", wait)


def test_no_request_can_answer_a_question(s):
    c = s.client()
    for more in ({"confirm": True}, {"yes": True}, {"force": True}):
        r = c.ask(1, "press", pid=1, names=["Send"], **more)
        assert r["error"]["code"] == "bad_request"
    for op in ("confirm", "yes", "answer"):
        assert c.ask(1, op)["error"]["code"] == "bad_request"
    assert s.presses() == []


def call(**more):
    return {"provider": "google", "model": "gemini-live-duplex-1", "purpose": "voice", "session": "s1", "task": "t1",
            "counting": "total", "units": [{"kind": "audio_seconds", "count": 60}], **more}


def test_usage_over_the_socket(s):
    c = s.client()
    m = c.ask(1, "record", call=call())["meter"]
    assert (m["limit"], m["price_known"], m["session_nanodollars"], m["day_nanodollars"]) == ("ok", True, 90000000, 90000000), m
    m = c.ask(2, "record", call=call(units=[{"kind": "audio_seconds", "count": 120}]))["meter"]
    assert m["day_nanodollars"] == 180000000
    file = s.home + "/model-usage.jsonl"
    assert stat.S_IMODE(os.stat(file).st_mode) == 0o600 and len(open(file).readlines()) == 2
    u = c.ask(3, "usage")["usage"]
    assert u["estimated"] and u["today"]["models"][0]["calls"] == 1 and u["month"]["cost_nanodollars"] == 180000000
    ask = {"provider": "google", "model": "gemini-live-1", "task": "t1"}
    assert c.ask(4, "allow", call=ask)["meter"]["limit"] == "ok"
    assert c.ask(5, "record", call=call(units=[{"kind": "audio_seconds", "count": 1334}]))["meter"]["limit"] == "reached"
    r = c.ask(6, "allow", call=ask)
    assert not r["ok"] and r["error"]["code"] == "over_limit" and "$2.0" in r["error"]["message"], r
    assert c.ask(7, "allow", call={"provider": "local", "model": "qwen"})["ok"]
    for op, more in (("record", {}), ("allow", {}), ("usage", {"call": call()}), ("ping", {"call": call()}),
                     ("record", {"call": call(model="he said hello")}), ("record", {"call": call(said="hello")}),
                     ("record", {"call": call(), "pid": 1}), ("record", {"call": call(units=[{"kind": "audio_seconds", "count": -1}])})):
        assert c.ask(8, op, **more)["error"]["code"] == "bad_request", (op, more)


def test_the_usage_command(s):
    s.client().ask(1, "record", call=call())
    code, out, _ = run(s, "usage")
    assert code == 0 and "Today: $0.0900 estimated" in out and "gemini-live-duplex-1" in out, out
    assert json.loads(run(s, "usage", "--json")[1])["today"]["cost_nanodollars"] == 90000000
    assert run(s, "usage", "limit", "day", "0.05")[0] == 0
    assert s.client().ask(2, "allow", call={"provider": "google", "model": "gemini-live-1"})["error"]["code"] == "over_limit"
    assert run(s, "usage", "limit", "day", "off")[0] == 0 and run(s, "usage", "limit", "day", "lots")[0] == 2
    assert s.client().ask(3, "allow", call={"provider": "google", "model": "gemini-live-1"})["ok"]
    assert run(s, "usage", "delete")[0] == 0 and not os.path.exists(s.home + "/model-usage.jsonl")
    assert s.client().ask(4, "usage")["usage"]["month"]["models"] == [] and run(s, "usage", "nonsense")[0] == 2


def test_usage_is_written_before_quit(s):
    c = s.client()
    for i in range(50):
        c.send(i, "record", call=call(counting="change"))
    c.send(99, "quit")
    s.p.wait(timeout=5)
    assert len(open(s.home + "/model-usage.jsonl").readlines()) == 50


KINDS = [("press", {"names": ["Send"]}, "Send"), ("type", {"name": "Reply", "text": "hello"}, "type:Reply:hello"),
         ("choose", {"path": ["File", "Move to Trash"]}, "choose:File>Move to Trash"), ("set", {"name": "Delete old mail", "on": True}, "set:Delete old mail:true")]


def lines(s, end=""):
    return open(s.log + end).read().splitlines() if os.path.exists(s.log + end) else []


def test_the_new_requests(s):
    c = s.client()
    assert c.ask(1, "press", pid=1, names=["a"], position=2) == {"id": 1, "ok": True, "pressed": 1}
    assert c.ask(2, "type", pid=1, name="City", text="a b") == {"id": 2, "ok": True}
    assert c.ask(3, "choose", pid=1, path=["File", "New"]) == {"id": 3, "ok": True}
    assert c.ask(4, "set", pid=1, name="Wrap", on=False) == {"id": 4, "ok": True, "changed": True}
    assert c.ask(5, "set", pid=1, name="already", on=True) == {"id": 5, "ok": True, "changed": False}
    assert c.ask(6, "wait", pid=1, name="here", timeout_ms=1000) == {"id": 6, "ok": True}
    assert c.ask(7, "wait", pid=1, window="gone", timeout_ms=50)["error"]["code"] == "timeout"
    assert c.ask(8, "type", pid=1, name="missing", text="")["error"]["code"] == "not_found"
    assert lines(s) == ["a#2", "type:City:a b", "choose:File>New", "set:Wrap:false"]
    # Nothing here is risky, so nothing had to be pinned.
    assert lines(s, ".pins") == []


def test_bad_new_requests(s):
    c = s.client()
    for op, more in (("press", {"names": ["a"], "position": 0}), ("press", {"names": ["a", "b"], "position": 1}), ("press", {"name": "a"}),
                     ("type", {"name": "a"}), ("type", {"text": "a"}), ("type", {"name": "", "text": "a"}), ("type", {"name": "a", "text": 5}),
                     ("type", {"name": "a", "text": "a", "position": 1}), ("choose", {}), ("choose", {"path": ["File"]}), ("choose", {"path": ["File", ""]}),
                     ("choose", {"path": ["a"] * 11}), ("choose", {"path": ["Apple", "Restart…"]}), ("choose", {"path": ["Apple", "Shut Down"]}), ("menu", {"path": ["File", "New"]}), ("set", {"name": "a"}), ("set", {"name": "a", "on": 1}),
                     ("wait", {"name": "a"}), ("wait", {"timeout_ms": 5}), ("wait", {"name": "a", "window": "b", "timeout_ms": 5}),
                     ("wait", {"name": "a", "timeout_ms": 60001}), ("wait", {"name": "a", "timeout_ms": 0}), ("list", {"name": "a"}), ("type", {"name": "a", "text": "a", "confirm": True})):
        r = c.ask(1, op, pid=1, **more)
        assert r["error"]["code"] == "bad_request", (op, more, r)
    for op, more in (("type", {"name": "a", "text": "a"}), ("wait", {"name": "a", "timeout_ms": 5}), ("stop", {"on": True})):
        assert c.ask(1, op, **more)["error"]["code"] == "bad_request", op
    assert lines(s) == []


def test_every_kind_asks_and_no_changes_nothing(s):
    for op, more, _ in KINDS:
        assert s.client().ask(1, op, pid=1, **more)["error"]["code"] == "declined", op
    assert lines(s) == ["asked"] * 4
    # A target that is not there fails before anyone is asked.
    assert s.client().ask(1, "press", pid=1, names=["Send later"])["error"]["code"] == "not_found"
    assert lines(s) == ["asked"] * 4


def test_a_target_that_macos_refuses_ends_the_request_before_the_question(s):
    r = s.client().ask(1, "press", pid=1, names=["a", "Send refused"])
    assert (r["ok"], r["pressed"], r["error"]["code"]) == (False, 0, "not_trusted"), r
    assert lines(s) == [] and lines(s, ".pins").count("+") == lines(s, ".pins").count("-") == 1


def test_every_kind_acts_after_a_yes(s):
    def yes(s):
        for op, more, line in KINDS:
            assert s.client().ask(1, op, pid=1, **more)["ok"], op
            assert lines(s)[-2:] == ["asked", line], op
        # The button that an earlier press brings up has no pin, but was in the question.
        assert s.client().ask(1, "press", pid=1, names=["a", "Send later"])["pressed"] == 2
        assert lines(s, ".pins").count("+") == lines(s, ".pins").count("-") > 0
    with_answer("yes", yes)


def test_every_kind_refuses_a_target_that_changed(s):
    def move(s):
        for op, more, _ in KINDS + [("press", {"names": ["a", "b", "Send"]}, "")]:
            r = s.client().ask(1, op, pid=1, **more)
            assert r["error"]["code"] == "changed" and r.get("pressed", 0) == 0, (op, r)
        assert lines(s) == ["asked", "moved"] * 5
        assert lines(s, ".pins").count("+") == lines(s, ".pins").count("-") > 0
    with_answer("move", move)


def test_stop_ends_a_question_of_every_kind(s):
    def wait(s):
        a, b = s.client(), s.client()
        for n, (op, more, _) in enumerate(KINDS):
            a.send(1, op, pid=1, **more)
            while len(lines(s)) == n:
                time.sleep(0.005)
            assert b.ask(2, "stop")["ok"] and a.read()["error"]["code"] == "stopped", op
        assert lines(s) == ["asked"] * 4
        assert lines(s, ".pins").count("+") == lines(s, ".pins").count("-") > 0
    with_answer("wait", wait)


def test_stop_ends_a_wait(s):
    a, b = s.client(), s.client()
    a.send(1, "wait", pid=1, name="never", timeout_ms=60000)
    time.sleep(0.05)
    start = time.perf_counter()
    assert b.ask(2, "stop")["ok"] and time.perf_counter() - start < 0.05
    assert a.read()["error"]["code"] == "stopped"


def test_typed_text_is_not_kept(s):
    c = s.client()
    secret = "correct horse battery"
    replies = [c.ask(1, "type", pid=1, name=n, text=secret) for n in ("City", "missing", "Reply")]
    c.ask(2, "record", call=call())
    kept = [open(os.path.join(d, f), errors="replace").read() for d, _, fs in os.walk(s.home) for f in fs if f != "control.sock"]
    assert kept and secret not in "".join(kept) + json.dumps(replies)


def test_the_new_commands(s):
    assert run(s, "1", "pick", "2", "a") == (0, "pressed a\n", "")
    assert run(s, "1", "type", "City", "Rome") == (0, "typed into City\n", "")
    assert run(s, "1", "choose", "File", "New") == (0, "chose File > New\n", "")
    assert run(s, "1", "set", "Wrap", "on") == (0, "set Wrap on\n", "")
    assert run(s, "1", "set", "already", "on") == (0, "already was already on\n", "")
    assert run(s, "1", "wait", "here", "1") == (0, "found here\n", "")
    assert run(s, "1", "wait-window", "gone", "1")[0] == 1
    assert run(s, "1", "type", "City")[0] == run(s, "1", "set", "a", "maybe")[0] == 2


class AllowedServer(Server):
    """The user said Yes to the fake apps before, so only risky actions ask. Only for fakes."""

    def start(self):
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "fake_app/main.blood")) as f:
            programs = re.findall(r'"(/[^"]*[.]app/Contents/MacOS/[^"]*)"', f.read()) + [os.path.realpath(self.dir) + "/Applications/Silent.app/program"]
        os.makedirs(self.home, 0o700, exist_ok=True)
        with open(self.home + "/allowed-apps.json", "w") as f:
            json.dump([{"program": p, "bundle_id": "test." + re.findall(r"([^/]*)[.]app/", p)[0]} for p in programs], f)
        super().start()


def make_apps(s, *names):
    for name in names:
        os.makedirs(os.path.join(s.dir, name))


def test_open(s):
    make_apps(s, "Applications/Calculator.app", "Applications/Utilities/Tool.app", "Applications/Impostor.app")
    c = s.client()
    for name in ("Calculator", "calculator", "CALCULATOR"):
        assert c.ask(1, "open", app=name) == {"id": 1, "ok": True, "pid": 2}
    assert run(s, "open", "Calculator") == (0, "opened Calculator, process ID 2\n", "")
    assert lines(s) == ["open:/Applications/Calculator.app"] * 4
    # What started is not what was checked.
    assert c.ask(2, "open", app="Impostor")["error"]["code"] == "wrong_app"


def test_open_takes_only_a_plain_name(s):
    make_apps(s, "Applications/Calculator.app")
    c = s.client()
    for app in ("", "/Applications/Calculator.app", "../Applications/Calculator", "Utilities/Tool", "http://a.example", "mailto:a",
                "file:///Applications/Calculator.app", "Calc\nulator", "Calculator\u0000", "x" * 256, 5, ["Calculator"]):
        assert c.ask(1, "open", app=app)["error"]["code"] == "bad_request", app
    for more in ({}, {"app": "Calculator", "pid": 1}, {"app": "Calculator", "args": ["x"]}, {"app": "Calculator", "path": ["a", "b"]}):
        assert c.ask(1, "open", **more)["error"]["code"] == "bad_request", more
    for app in ("Calc", "Calculator.app", "Calculator --help", "-a Calculator", "Nope"):
        assert c.ask(1, "open", app=app)["error"]["code"] == "not_found", app
    for app in ("Blood Drive", "blood drive"):
        assert c.ask(1, "open", app=app)["error"]["code"] == "own_window", app
    assert lines(s) == []


def test_open_stays_in_the_app_folders(s):
    root = os.path.realpath(s.dir)
    make_apps(s, "Applications/Real.app", "Applications/Suite/Calculator.app", "Applications/Suite/Deep/Deeper.app", "Applications/Utilities", "Downloads/Loaded.app", "Volumes/Image/Mounted.app", "Volumes/Image/InLinked.app")
    open(root + "/Applications/Letter.txt", "w").close()
    open(root + "/Applications/File.app", "w").close()
    os.symlink(root + "/Downloads/Loaded.app", root + "/Applications/Loaded.app")
    os.symlink(root + "/Volumes/Image/Mounted.app", root + "/Applications/Mounted.app")
    os.symlink("../Downloads/Loaded.app", root + "/Applications/Relative.app")
    os.symlink(root + "/Applications/Letter.txt", root + "/Applications/Letter.app")
    os.symlink(root + "/nowhere.app", root + "/Applications/Broken.app")
    # A whole folder that is a link, as ~/Applications could be.
    os.symlink(root + "/Volumes/Image", root + "/linked")
    os.symlink(root + "/Volumes/Image", root + "/Applications/Linked Suite")
    c = s.client()
    for app in ("Loaded", "Mounted", "Relative", "Letter", "Letter.txt", "File", "Broken", "InLinked", "Deeper"):
        assert c.ask(1, "open", app=app)["error"]["code"] == "not_found", app
    assert lines(s) == []
    # Such as "DaVinci Resolve/DaVinci Resolve.app".
    assert c.ask(2, "open", app="Calculator")["ok"]


def test_an_added_app_opens_from_any_folder(s):
    root = os.path.realpath(s.dir)
    make_apps(s, "Tools/Calculator.app", "Tools/Impostor.app", "Applications/Impostor.app", "Tools/Real.app")
    os.symlink(root + "/Tools/Real.app", root + "/Tools/Link.app")
    c = s.client()
    assert c.ask(1, "open", app="Calculator")["error"]["code"] == "not_found"
    save(s, "settings.json", {"added_apps": [{"path": f"{root}/Tools/{n}.app", "bundle_id": "x", "names": []} for n in ("Calculator", "Impostor", "Link", "Gone")]})
    assert c.ask(2, "open", app="calculator")["ok"] and lines(s)[-1] == "open:/Tools/Calculator.app"
    # Two apps with one name, a link and a missing app.
    assert c.ask(3, "open", app="Impostor")["error"]["code"] == "ambiguous"
    for name in ("Link", "Real", "Gone"):
        assert c.ask(4, "open", app=name)["error"]["code"] == "not_found", name


def test_open_refuses_a_shared_name(s):
    make_apps(s, "Applications/Calculator.app", "Applications/Utilities/calculator.app", "Applications/Impostor.app")
    c = s.client()
    assert c.ask(1, "open", app="Calculator")["error"]["code"] == "ambiguous"
    assert lines(s) == []
    # A second name for the same app is not a second app.
    os.symlink("../Impostor.app", s.dir + "/Applications/Utilities/Impostor.app")
    assert c.ask(2, "open", app="Impostor")["error"]["code"] == "wrong_app"


def test_open_always_goes_through_the_check(s):
    make_apps(s, "Applications/Asker.app", "Applications/Nameless.app", "Applications/Moving.app")
    c = s.client()
    # Only control.check knows the program that shows the questions, and refuses an empty path.
    assert c.ask(1, "open", app="Asker")["error"]["code"] == "declined"
    assert c.ask(2, "open", app="Nameless")["error"]["code"] == "no_app"
    assert c.ask(3, "open", app="Moving")["error"]["code"] == "changed"
    for name in ("5", "Send"):
        assert c.ask(4, "press", pid=3, names=[name])["error"]["code"] == "no_app"
    assert lines(s) == []


def test_nothing_opens_while_a_question_is_open(s):
    def wait(s):
        make_apps(s, "Applications/Calculator.app")
        a, b, c = s.client(), s.client(), s.client()
        press(a, 1, "Send")
        while not lines(s):
            time.sleep(0.005)
        b.send(2, "open", app="Calculator")
        time.sleep(0.2)
        assert lines(s) == ["asked"]
        assert c.ask(3, "stop") == {"id": 3, "ok": True, "cancelled": 1}
        assert a.read()["error"]["code"] == b.read()["error"]["code"] == "stopped"
        assert lines(s) == ["asked"]
        assert b.ask(4, "open", app="Calculator")["ok"]
    with_answer("wait", wait)


def test_stop_ends_an_open(s):
    make_apps(s, "Applications/Silent.app")
    a, b = s.client(), s.client()
    a.send(1, "open", app="Silent")
    while not lines(s):
        time.sleep(0.005)
    start = time.perf_counter()
    assert b.ask(2, "stop")["ok"] and time.perf_counter() - start < 0.05
    assert a.read()["error"]["code"] == "stopped"


def test_submit(s):
    c = s.client()
    # The fake field "Library" says that it is a search field. No question.
    assert c.ask(1, "submit", pid=1, name="Library", session="s1") == {"id": 1, "ok": True} and lines(s) == ["submit:Library"]
    # A chat box asks, whatever its label says. The answer here is No.
    for name in ("Message", "Search", "Find", "AXSearchField"):
        assert c.ask(2, "submit", pid=1, name=name)["error"]["code"] == "declined", name
        assert "press Return in the field “%s”" % name in lines(s, ".questions")[-1]
    assert lines(s) == ["submit:Library"] + ["asked"] * 4
    # No question for what can't work, and none is done if the field changes its kind after the look.
    assert c.ask(3, "submit", pid=1, name="mute")["error"]["code"] == "no_submit"
    assert c.ask(4, "submit", pid=1, name="flips")["error"]["code"] == "changed"
    assert len(lines(s)) == 5
    for more in ({}, {"name": ""}, {"name": "Library", "text": "x"}, {"name": "Library", "search": True}, {"names": ["Library"]}):
        assert c.ask(5, "submit", pid=1, **more)["error"]["code"] == "bad_request", more
    assert run(s, "1", "submit", "Library") == (0, "pressed Return in Library\n", "")
    log = c.ask(6, "report", about="actions")["report"]["actions"]
    assert [(d["action"], d["done"], d["code"], d.get("action_answer")) for d in log[:2]] == [("submit", 1, "ok", None), ("submit", 0, "declined", "no")]
    # The log has no field name, as for type.
    text = open(s.home + "/actions.jsonl").read()
    assert "Library" not in text and "Message" not in text and "names" not in text
    save(s, "settings.json", {"confirm": "every"})
    assert c.ask(7, "submit", pid=1, name="Library")["error"]["code"] == "declined"


def test_a_search_field_without_a_name(s):
    c = s.client()
    assert c.ask(1, "type", pid=1, search=True, text="jazz")["ok"] and c.ask(2, "submit", pid=1, search=True)["ok"]
    assert lines(s) == ["type::jazz", "submit:"]
    for more in ({"search": False}, {"search": True, "name": ""}, {"search": True, "name": "Library"}, {"search": "x"}):
        for op, text in (("type", {"text": "x"}), ("submit", {})):
            assert c.ask(3, op, pid=1, **more, **text)["error"]["code"] == "bad_request", (op, more)
    assert c.ask(4, "set", pid=1, search=True, on=True)["error"]["code"] == "bad_request"
    assert run(s, "1", "type", "", "x")[0] == 2 and run(s, "1", "submit", "")[0] == 2 and len(lines(s)) == 2
    save(s, "settings.json", {"confirm": "every"})
    assert c.ask(5, "type", pid=1, search=True, text="a")["error"]["code"] == "declined"
    assert "in the search field without a name" in lines(s, ".questions")[-1]


def test_submit_after_a_yes_and_a_stop(s):
    def yes(s):
        assert s.client().ask(1, "submit", pid=1, name="Message")["ok"] and lines(s) == ["asked", "submit:Message"]
        assert len(lines(s, ".pins")) and "".join(lines(s, ".pins")).count("+") == "".join(lines(s, ".pins")).count("-")
    with_answer("yes", yes)

    def moved(s):
        assert s.client().ask(1, "submit", pid=1, name="Message")["error"]["code"] == "changed" and "submit:Message" not in lines(s)
    with_answer("move", moved)

    def stop(s):
        a, b = s.client(), s.client()
        a.send(1, "submit", pid=1, name="Message")
        while not lines(s):
            time.sleep(0.005)
        assert b.ask(2, "stop")["ok"] and a.read()["error"]["code"] == "stopped" and lines(s) == ["asked"]
    with_answer("wait", stop)


def with_env(test, **env):
    s = Server(**env)
    try:
        return test(s)
    finally:
        s.end()


def save(s, name, value):
    with open(os.path.join(s.home, name), "w") as f:
        f.write(value if isinstance(value, str) else json.dumps(value))


def allowed(s):
    file = s.home + "/allowed-apps.json"
    return json.load(open(file)) if os.path.exists(file) else []


FAKE = {"program": "/Applications/Fake.app/Contents/MacOS/Fake", "bundle_id": "test.Fake"}
# One request of every kind that reads or changes an app. The first list names no process.
EVERY_KIND = [("list", {}), ("list", {"pid": 1}), ("menus", {"pid": 1}), ("wait", {"pid": 1, "name": "here", "timeout_ms": 50}), ("press", {"pid": 1, "names": ["a"]}),
              ("type", {"pid": 1, "name": "City", "text": "a"}), ("submit", {"pid": 1, "name": "Library"}),
              ("type", {"pid": 1, "search": True, "text": "a"}), ("submit", {"pid": 1, "search": True}), ("choose", {"pid": 1, "path": ["File", "New"]}),
              ("set", {"pid": 1, "name": "Wrap", "on": True}), ("marks", {"pid": 1}), ("select", {"pid": 1, "name": "Ann"}), ("hit", {"pid": 1, "number": 2, "name": "b"}),
              ("keys", {"pid": 1, "keys": ["command", "t"]}), ("insert", {"pid": 1, "text": "tea"}), ("open", {"app": "Calculator"})]


def test_no_app_is_used_before_a_yes(s):
    def no(s):
        make_apps(s, "Applications/Calculator.app")
        for n, (op, more) in enumerate(EVERY_KIND):
            r = s.client().ask(1, op, **more)
            assert r["error"]["code"] == "declined" and "controls" not in r and len(lines(s, ".apps")) == n + 1, (op, r)
        # No covers one request only, nothing was done, and nothing is remembered.
        assert lines(s) == [] and lines(s, ".pins") == [] and allowed(s) == []
        assert lines(s, ".apps")[-1] == "Allow Blood Drive to use “Calculator”?"
    with_env(no, FAKE_APP_ANSWER="no")


def test_a_close_asks_every_time(s):
    make_apps(s, "Applications/Calculator.app", "Applications/Fake.app", "Applications/Idle.app")
    c = s.client()
    r = c.ask(1, "close", app="calculator")
    assert r["error"]["code"] == "declined" and s.presses() == ["asked"], r
    # An app that does not run, or that is unknown, needs no question.
    assert c.ask(2, "close", app="Idle")["error"]["code"] == "not_open" and c.ask(3, "close", app="Nothing")["error"]["code"] == "not_found"
    assert c.ask(4, "close", app="Blood Drive")["error"]["code"] == "own_window" and c.ask(5, "close")["error"]["code"] == "bad_request"
    assert s.presses() == ["asked"] and "Work that is not saved can be lost" in lines(s, ".questions")[0] and "close “Calculator”?" in lines(s, ".questions")[0]
    # The log says which app was not open, and has no name that is not an installed app.
    log = [(d["code"], d.get("app")) for d in c.ask(6, "report", about="actions")["report"]["actions"]]
    assert ("not_open", "Idle") in log and ("not_found", None) in log, log

    def yes(s):
        make_apps(s, "Applications/Calculator.app", "Applications/Fake.app")
        c = s.client()
        for id in (1, 2):
            assert c.ask(id, "close", app="Calculator") == {"id": id, "ok": True}
        assert s.presses() == ["asked", "close:2"] * 2
        # The Yes is only for the close. It does not let anybody use the app.
        assert allowed(s) == [] and lines(s, ".apps") == []
        assert c.ask(3, "close", app="Fake")["error"]["code"] == "still_open"
        r = c.ask(4, "close", app="Calculator", caller="Claude Code")
        assert r["ok"] and lines(s, ".questions")[-1].endswith("Claude Code asked for this."), r
        with open(s.home + "/settings.json", "w") as f:
            json.dump({"blocked_apps": ["test.Fake"]}, f)
        assert c.ask(5, "close", app="Fake")["error"]["code"] == "blocked_app"
        last = c.ask(6, "report", about="actions", last=1)["report"]["actions"][0]
        assert (last["action"], last["app"], last["code"]) == ("close", "Fake", "blocked_app"), last
    with_answer("yes", yes)


def test_yes_is_remembered_and_can_be_taken_back(s):
    c = s.client()
    assert c.ask(1, "list")["ok"] and allowed(s) == [FAKE]
    s.p.kill()
    s.p.wait()
    s.env["FAKE_APP_ANSWER"] = "no"
    s.start()
    c = s.client()
    for op, more in EVERY_KIND[:-1]:
        assert c.ask(2, op, **more)["ok"], op
    assert len(lines(s, ".apps")) == 1
    assert c.ask(3, "forget", app="com.example.none") == {"id": 3, "ok": True, "changed": False}
    assert c.ask(4, "forget", app="test.Fake") == {"id": 4, "ok": True, "changed": True} and allowed(s) == []
    assert c.ask(5, "list")["error"]["code"] == "declined"


def test_another_program_with_the_same_process_id_gets_nothing(s):
    other = "/Applications/Other.app/Contents/MacOS/Other"
    # It changes while the question about the app is open.
    save(s, "../log.next", other)
    assert s.client().ask(1, "press", pid=1, names=["a"])["error"]["code"] == "changed" and lines(s) == [] and allowed(s) == []
    # It changes while a list, a wait or the first press runs. What was read is not given away.
    for op, more, done in (("list", {"pid": 1}, 0), ("wait", {"pid": 1, "name": "here", "timeout_ms": 50}, 0), ("press", {"pid": 1, "names": ["a", "b"]}, 1)):
        save(s, "../log.program", FAKE["program"])
        assert s.client().ask(2, "list", pid=1)["ok"]
        save(s, "../log.next", other)
        r = s.client().ask(3, op, **more)
        assert r["error"]["code"] == "changed" and "controls" not in r and r.get("pressed", 0) == done, (op, r)
    assert lines(s) == ["a"]
    # A failure can name what is in the window, and that can be the other program's.
    save(s, "../log.program", FAKE["program"])
    save(s, "../log.next", other)
    assert s.client().ask(4, "press", pid=1, names=["missing"])["error"]["code"] == "changed"


MOVED = "/private/var/folders/x/X/%d/d/Wrapper/Phone.app/Phone"


def test_an_app_that_macos_runs_from_another_folder(s):
    make_apps(s, "Applications/Impostor.app")
    bundle = os.path.realpath(s.dir) + "/Applications/Impostor.app"
    save(s, "../log.program", MOVED % 1)
    save(s, "../log.copies", bundle + "/program")
    c = s.client()
    # Other code, no signature, and one that can't be read. The Yes was for the installed app.
    for running, file in (("c2", "c1"), ("", "c1"), ("c1", "")):
        save(s, "../log.running-code", running)
        save(s, "../log.file-code", file)
        assert c.ask(1, "open", app="Impostor")["error"]["code"] == "wrong_app", (running, file)
    save(s, "../log.running-code", "c1")
    save(s, "../log.file-code", "c1")
    # The same code, but not in a folder that macOS made.
    save(s, "../log.program", "/tmp/Phone.app/Phone")
    assert c.ask(1, "open", app="Impostor")["error"]["code"] == "wrong_app"
    save(s, "../log.program", MOVED % 1)
    save(s, "../log.id", "com.example.phone")
    c.ask(2, "forget", app="test.Impostor")
    asked = len(lines(s, ".apps"))
    assert c.ask(3, "open", app="Impostor") == {"id": 3, "ok": True, "pid": 1}
    assert allowed(s) == [{"program": bundle + "/program", "bundle_id": "com.example.phone"}]
    # Every other request goes on without a question, also after the next start.
    for n in (1, 2):
        save(s, "../log.program", MOVED % n)
        for op, more in EVERY_KIND[:-1]:
            assert c.ask(4, op, **more)["ok"], op
    assert len(lines(s, ".apps")) == asked + 1
    # Another start of the same app during a request is another process.
    save(s, "../log.next", MOVED % 3)
    assert c.ask(5, "list", pid=1)["error"]["code"] == "changed"
    save(s, "settings.json", {"blocked_apps": [bundle]})
    for op, more in EVERY_KIND[:-1]:
        assert c.ask(6, op, **more)["error"]["code"] == "blocked_app", op
    save(s, "settings.json", {})
    save(s, "../log.running-code", "c2")
    assert c.ask(7, "list", pid=1)["ok"] and len(lines(s, ".apps")) == asked + 2


def test_stop_ends_the_question_about_an_app(s):
    def wait(s):
        a, b = s.client(), s.client()
        a.send(1, "list", pid=1)
        while not lines(s, ".apps"):
            time.sleep(0.005)
        assert b.ask(2, "stop")["ok"] and a.read()["error"]["code"] == "stopped" and allowed(s) == []
        assert b.ask(3, "report", about="actions")["report"]["actions"][-1]["app_answer"] == "stopped"
    with_env(wait, FAKE_APP_ANSWER="wait")


def test_the_never_touch_list_over_the_socket(s):
    make_apps(s, "Applications/Calculator.app")
    c = s.client()
    assert c.ask(1, "list")["ok"]
    for id in ("com.apple.Passwords", "com.1password.1password", "com.apple.Terminal", "com.apple.Automator", "com.apple.shortcuts", "com.chase"):
        save(s, "../log.id", id)
        for op, more in EVERY_KIND:
            assert c.ask(2, op, **more)["error"]["code"] == "blocked_app", (id, op)
    save(s, "../log.id", "local.blood-drive.voice")
    for op, more in EVERY_KIND:
        assert c.ask(3, op, **more)["error"]["code"] == "own_window", op
    assert len(lines(s, ".apps")) == 1 and lines(s) == []


def test_no_request_can_loosen_a_rule(s):
    save(s, "settings.json", {"blocked_apps": ["test.Fake"], "confirm": "every"})
    before = open(s.home + "/settings.json").read()
    c = s.client()
    app = {"app": "test.Fake"}
    for op, more in (("allow_app", app), ("unblock", app), ("remember", app), ("settings", {"confirm": "risky"}), ("set", {"confirm": "risky"}),
                     ("forget", {**app, "allowed": True}), ("forget", {**app, "pid": 1}), ("list", {"pid": 1, "allowed": True}), ("list", {"pid": 1, "app": "x"}),
                     ("press", {"pid": 1, "names": ["a"], "confirm": "risky"}), ("allow", app), ("forget", {})):
        assert c.ask(1, op, **more)["error"]["code"] == "bad_request", (op, more)
    # Taking back a Yes does not touch a block.
    assert c.ask(2, "forget", **app)["changed"] is False
    assert c.ask(3, "list", pid=1)["error"]["code"] == "blocked_app"
    assert open(s.home + "/settings.json").read() == before and allowed(s) == [] and lines(s, ".questions") == []


def test_settings_count_at_once(s):
    c = s.client()
    assert press(c, 1, "a").read()["ok"]
    save(s, "settings.json", {"confirm": "every"})
    assert press(c, 2, "a", "b").read()["error"]["code"] == "declined" and lines(s) == ["a", "asked"]
    assert "“a”, then press the button “b”" in lines(s, ".questions")[-1]
    # A list and a wait change nothing, so there is no question.
    assert c.ask(3, "list")["ok"] and c.ask(3, "wait", pid=1, name="here", timeout_ms=50)["ok"] and len(lines(s, ".questions")) == 2
    assert press(c, 4, *["x" * 100 + str(i) for i in range(20)]).read()["error"]["code"] == "too_long"
    save(s, "settings.json", {"blocked_apps": ["test.Fake"]})
    assert press(c, 5, "a").read()["error"]["code"] == "blocked_app"
    save(s, "settings.json", "{")
    assert press(c, 6, "a").read()["error"]["code"] == "bad_settings"
    save(s, "settings.json", {})
    assert press(c, 7, "a").read()["ok"] and lines(s) == ["a", "asked", "a"]


def test_every_asks_before_an_app_opens(s):
    make_apps(s, "Applications/Calculator.app")
    save(s, "settings.json", {"confirm": "every"})
    assert s.client().ask(1, "open", app="Calculator")["error"]["code"] == "declined" and lines(s) == ["asked"]


def test_the_action_log(s):
    c = s.client()
    assert press(c, 1, "Save", "missing").read()["pressed"] == 1
    c.ask(2, "type", pid=1, name="Diary field", text="dear diary", session="s1")
    c.ask(3, "type", pid=1, name="Reply", text="dear reader", session="s1")
    c.ask(4, "set", pid=1, name="Private box", on=True)
    c.ask(5, "choose", pid=1, path=["File", "New"], session="s1")
    press(c, 6, "invented by a model missing").read()
    press(c, 7, "n" * 200).read()
    press(c, 8, "Send").read()
    c.ask(9, "wait", pid=1, name="Secret wait", timeout_ms=10)
    r = c.ask(10, "report", about="actions")["report"]
    got = [(d["action"], d.get("names"), d["done"], d["code"], d.get("session"), d.get("action_answer")) for d in r["actions"]]
    assert got[0] == ("press", ["Save"], 1, "not_found", None, None), got[0]
    assert got[1:5] == [("type", None, 1, "ok", "s1", None), ("type", None, 0, "declined", "s1", "no"), ("set", None, 1, "ok", None, None), ("choose", ["File > New"], 1, "ok", "s1", None)], got
    assert got[6][1] == ["n" * 80 + "…"] and got[7] == ("press", ["Send"], 0, "declined", None, "no") and got[8][:4] == ("wait", None, 0, "timeout"), got
    assert all(d["ms"] < 20000 for d in r["actions"]) and r["actions"][8]["ms"] >= 10, r["actions"]
    assert r["actions"][0]["app"] == "Fake" and r["actions"][0]["app_answer"] == "yes" and "app_answer" not in r["actions"][1]
    text = open(s.home + "/actions.jsonl").read()
    for private in ("diary", "Diary", "reader", "Reply", "Private", "Secret"):
        assert private not in text, private
    assert len(c.ask(11, "report", about="actions", last=2)["report"]["actions"]) == 2
    for f in set(os.listdir(s.home)) - {".control.sock.lock"}:
        assert stat.S_IMODE(os.stat(os.path.join(s.home, f)).st_mode) == 0o600, f


def test_a_missing_name_is_not_in_the_log(s):
    press(s.client(), 1, "a", "missing").read()
    s.client().ask(2, "press", pid=1, names=["missing"])
    s.client().ask(3, "press", pid=1, names=["Send later"])
    # The log is written after the reply. A report waits for it.
    assert len(s.client().ask(4, "report", about="actions")["report"]["actions"]) == 3
    text = open(s.home + "/actions.jsonl").read()
    assert text.count("\n") == 3 and "missing" not in text and "later" not in text, text


def test_the_reports(s):
    c = s.client()
    c.ask(1, "record", call=call())
    c.ask(2, "press", pid=1, names=["a", "b"], session="s1")
    x = c.ask(3, "report", about="session", session="s1")["report"]["receipt"]
    assert (x["recorded"], x["seconds"], x["actions"], x["cost_nanodollars"], x["cost"]) == (True, 60, 2, 90000000, "$0.0900 estimated"), x
    x = c.ask(4, "report", about="session", session="other")["report"]["receipt"]
    assert x == {"session": "other", "recorded": False, "cost": "not recorded"}
    day = c.ask(5, "report", about="sent")["report"]["days"][-1]
    assert day["state"] == "sent" and day["services"][0]["connected_seconds"] == 60, day
    for more in ({}, {"about": "all"}, {"about": "session"}, {"about": "sent", "last": 5}, {"about": "actions", "last": 0}, {"about": "actions", "last": 1001},
                 {"about": "session", "session": "he said hello"}, {"about": "sent", "session": "s1"}):
        assert c.ask(6, "report", **more)["error"]["code"] == "bad_request", more
    assert c.ask(7, "press", pid=1, names=["a"], session="he said hello")["error"]["code"] == "bad_request"


def test_records_off(s):
    c = s.client()
    c.ask(1, "record", call=call())
    c.ask(2, "list")
    save(s, "settings.json", {"keep_records": "off"})
    c.ask(3, "record", call=call(units=[{"kind": "audio_seconds", "count": 1400}]))
    press(c, 4, "a").read()
    r = c.ask(5, "report", about="sent")["report"]
    assert r["records"] == "off" and r["days"][-1]["state"] == "not_recorded", r
    assert not {"actions.jsonl", "model-usage.jsonl"} & set(os.listdir(s.home))
    # The daily limit still counts what was used before and after.
    assert c.ask(6, "allow", call={"provider": "google", "model": "gemini-live-1"})["error"]["code"] == "over_limit"


def test_a_crash_in_the_cleanup_loses_nothing(s):
    file = s.home + "/actions.jsonl"
    line = '{"at":"%s","action":"list","done":0,"code":"ok","app":"%d"}\n'
    now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    new = "".join(line % (now, i) for i in range(20000))
    whole = "".join(line % ("2026-01-01T00:00:00Z", i) for i in range(100000)) + new
    seen = set()
    for wait in (0.0, 0.05, 0.1, 0.15, 0.2, 0.25, 0.3, 0.4):
        s.p.kill()
        s.p.wait()
        with open(file, "w") as f:
            f.write(whole)
        s.start()
        time.sleep(wait)
        s.p.kill()
        s.p.wait()
        text = open(file).read()
        assert text in (whole, new), (wait, len(text))
        seen.add(text == new)
        s.start()
    assert s.client().ask(1, "report", about="actions", last=1)["report"]["actions"][0]["app"] == "19999"
    assert open(file).read() == new and not [f for f in os.listdir(s.home) if "tmp" in f]
    assert False in seen, "no kill was early enough"


def test_a_busy_client_does_not_stop_the_cleanup(s):
    def busy(s):
        c = s.client()
        # The cleanup at the start is over when this has its answer.
        assert c.ask(1, "usage")["ok"]
        save(s, "actions.jsonl", '{"at":"2026-01-01T00:00:00Z","action":"list","done":0,"code":"ok"}\n')
        # Without a pause longer than the 100 ms, so only the clock can start it.
        end = time.time() + 5
        while os.path.exists(s.home + "/actions.jsonl") and time.time() < end:
            c.ask(1, "ping")
        assert not os.path.exists(s.home + "/actions.jsonl")
    with_env(busy, FAKE_CLEAN_MS="100")


def test_the_report_and_apps_commands(s):
    c = s.client()
    c.ask(1, "record", call=call())
    c.ask(2, "press", pid=1, names=["Sa\x1b[31mve"], session="s1")
    code, out, _ = run(s, "report", "actions", "5")
    assert code == 0 and "Fake: press" in out and "\x1b" not in out, out
    assert "1.0 minutes, 1 actions, $0.0900 estimated" in run(s, "report", "session", "s1")[1]
    assert "connected for 1 min 0 s, also in silence" in run(s, "report", "sent")[1]
    assert json.loads(run(s, "report", "sent", "--json")[1])["days"][-1]["state"] == "sent"
    for bad in (["report"], ["report", "actions", "0"], ["report", "session"], ["report", "sent", "x"], ["apps", "allow", "x"], ["apps", "x"]):
        assert run(s, *bad)[0] == 2, bad
    out = run(s, "apps")[1]
    assert "test.Fake  /Applications/Fake.app" in out and "com.apple.Passwords" in out
    assert json.loads(run(s, "apps", "--json")[1])["allowed"] == [FAKE]
    assert run(s, "apps", "forget", "test.Fake")[0] == 0 and run(s, "apps", "forget", "test.Fake")[0] == 1 and allowed(s) == []
    # Without the background app, the command changes the file itself.
    c.ask(3, "list")
    s.p.kill()
    s.p.wait()
    assert allowed(s) == [FAKE] and run(s, "apps", "forget", FAKE["program"])[0] == 0 and allowed(s) == []



def test_a_task_hears_of_a_stop_at_once(s):
    t, other = s.client(), s.client()
    # The question about the app comes first, and a task hears of it like of any other question.
    assert other.ask(9, "list")["ok"]
    t.send(1, "task")
    assert press(t, 2, "a").read()["ok"], "a task must not hold up its own actions"
    assert press(other, 1, "b").read()["ok"], "or those of others"
    assert t.ask(3, "task")["error"]["code"] == "bad_request"
    start = time.perf_counter()
    other.send(2, "stop")
    r = t.read()
    assert (r["id"], r["error"]["code"]) == (1, "stopped") and time.perf_counter() - start < 0.05, r
    assert other.read()["ok"]
    # The stop came before this, so it must not run. A new task may.
    assert press(t, 4, "late").read()["error"]["code"] == "stopped"
    assert t.ask(5, "ping")["ok"] and press(other, 3, "c").read()["ok"]
    t.send(6, "task")
    assert press(t, 7, "d").read()["ok"] and s.presses() == ["a", "b", "c", "d"]


def test_a_task_ends_with_its_connection(s):
    t, other = s.client(), s.client()
    t.send(1, "task")
    press(t, 2, *["run"] * 100)
    time.sleep(0.05)
    t.close()
    start = time.perf_counter()
    assert press(other, 1, "mine").read()["ok"] and time.perf_counter() - start < 0.1
    # Its place is free again: many tasks can come and go.
    for i in range(200):
        c = s.client()
        c.send(1, "task")
        assert c.ask(2, "ping")["ok"]
        c.close()
    assert other.ask(2, "ping")["ok"]


def test_a_quit_ends_a_task(s):
    t = s.client()
    t.send(1, "task")
    assert t.ask(2, "ping")["ok"] and s.client().ask(1, "quit")["ok"]
    assert t.read()["error"]["code"] == "stopped" and s.p.wait(timeout=2) == 0


def test_a_task_hears_of_its_own_question(s):
    t, other = s.client(), s.client()
    t.send(7, "task")
    assert press(other, 1, "Send").read()["error"]["code"] == "declined"
    press(t, 8, "a", "Send", "Delete")
    # A No ends it, so the second name does not ask.
    got = [t.read() for _ in range(3)]
    assert got[:2] == [{"id": 7, "ok": True, "question": "open"}, {"id": 7, "ok": True, "question": "closed"}], got
    assert got[2]["id"] == 8 and got[2]["error"]["code"] == "declined"
    assert press(t, 9, "slow").read()["id"] == 9
    # Without a task, there is only the reply.
    assert press(other, 2, "Send").read()["id"] == 2 and other.ask(3, "ping")["id"] == 3

    def wait(s):
        t = s.client()
        t.send(1, "task"), press(t, 2, "Send")
        assert t.read()["question"] == "open"
        s.client().send(1, "stop")
        assert [(r["id"], r.get("question") or r["error"]["code"]) for r in (t.read(), t.read())] == [(1, "stopped"), (2, "stopped")]
    with_answer("wait", wait)


def test_everyday_actions(s):
    c = s.client()
    assert c.ask(1, "front") == {"id": 1, "ok": True, "front": {"pid": 1, "app": "Fake", "allowed": True, "browser": False}} and lines(s, ".apps") == []
    # An app that an assistant may not use yet is not allowed, and neither is a blocked one.
    assert not c.ask(1, "front", caller="Claude")["front"]["allowed"]
    # The Mac itself: no question, only names from the list, and nothing for assistants.
    assert c.ask(1, "mac", name="volume 50") == {"id": 1, "ok": True, "answer": "Done: volume 50."}
    for bad in [dict(name="volume 101"), dict(name="rm"), dict(name="volume 5; rm"), dict(name="mute", caller="Claude"), dict()]: assert c.ask(1, "mac", **bad)["error"]["code"] == "bad_request", bad
    marks = c.ask(2, "marks", pid=1)["controls"]
    assert marks[0]["number"] == 1 and marks[0]["place"]["height"] == 18, marks[0]
    assert c.ask(3, "front")["front"]["allowed"]
    for op, more in [("select", {"name": "Ann"}), ("hit", {"number": 2, "name": "b"}), ("keys", {"keys": ["command", "t"]}), ("insert", {"text": "tea"})]:
        assert c.ask(4, op, pid=1, **more)["ok"], op
    assert s.presses() == ["mac:volume", "50", "select:Ann", "hit:2:b", "keys:command+t", "insert:tea"]
    for op, more in [("keys", {"keys": []}), ("keys", {"keys": ["command"]}), ("keys", {"keys": ["command", "nokey"]}), ("insert", {"text": ""}), ("hit", {"name": "b"}), ("hit", {"number": 0, "name": "b"}),
                     ("select", {}), ("keys", {"keys": ["command", "t"], "text": "x"})]:
        assert c.ask(5, op, pid=1, **more)["error"]["code"] == "bad_request", (op, more)
    # What looks risky asks here, too. The fake user says No.
    for op, more in [("hit", {"number": 1, "name": "Send"}), ("hit", {"number": 1, "name": "Replace"}), ("keys", {"keys": ["command", "q"], "said": True}), ("keys", {"keys": ["command", "return"], "said": True}), ("keys", {"keys": ["command", "delete"], "said": True}),
                     ("keys", {"keys": ["return"]}), ("keys", {"keys": ["space"]}), ("keys", {"keys": ["command", "v"]}), ("insert", {"text": "rm x\n"})]:
        n = s.presses().count("asked")
        assert c.ask(6, op, pid=1, **more)["error"]["code"] == "declined" and s.presses().count("asked") == n + 1, (op, more)
    for keys in (["return"], ["space"], ["command", "v"]):
        assert c.ask(7, "keys", pid=1, keys=keys, said=True)["ok"], keys
    # The user's own clear words are a Yes, but not for what is hard to undo, and not for an assistant.
    assert c.ask(8, "hit", pid=1, number=1, name="Send", said=True)["ok"]
    assert c.ask(8, "hit", pid=1, number=1, name="Delete", said=True)["error"]["code"] == "declined"
    assert c.ask(8, "hit", pid=1, number=1, name="Send", said=True, caller="Claude")["error"]["code"] == "declined"
    # Typed text and addresses stay out of the log.
    log = json.dumps(c.ask(8, "report", about="actions"))
    assert "tea" not in log and "Ann" not in log and '"insert"' in log, log


def test_web_addresses(s):
    make_apps(s, "Applications/Google Chrome.app", "Applications/Notes.app")
    c = s.client()
    assert c.ask(1, "visit", url="https://mail.google.com/", said=True) == {"id": 1, "ok": True, "pid": 9}
    assert s.presses()[-1] == "visit:/Applications/Safari.app:https://mail.google.com/"
    assert c.ask(2, "visit", app="Google Chrome", url="https://mail.google.com/", said=True)["ok"]
    assert s.presses()[-2:] == ["visit:/Applications/Google", "Chrome.app:https://mail.google.com/"]
    assert c.ask(3, "visit", app="Notes", url="https://a.com/", said=True)["error"]["code"] == "not_possible"
    done = len(s.presses())
    for url in ("", "a.com", "file:///etc/passwd", "javascript:alert(1)", "ssh://a.com", "https://", "https://bank.com@evil.example/", "https://a.com/ b", "https://a.com/\\", "https://a\n.com", "https://" + "a" * 3000 + ".com"):
        assert c.ask(4, "visit", url=url, said=True)["error"]["code"] == "bad_request", url
    assert len(s.presses()) == done
    # One that the user did not say is shown first, and an assistant can't claim it.
    assert c.ask(5, "visit", url="https://evil.example/?q=secret")["error"]["code"] == "declined" and "evil.example/?q=secret" in lines(s, ".questions")[-1]
    assert c.ask(6, "visit", url="https://evil.example/", said=True, caller="Claude")["error"]["code"] == "declined"


def test_an_app_that_the_user_means_needs_no_yes(s):
    def no(s):
        make_apps(s, "Applications/Calculator.app")
        c = s.client()
        for op, more in EVERY_KIND:
            if op != "list" or more:
                assert c.ask(1, op, meant=True, **more)["ok"], op
        # Nothing is remembered, an assistant can't claim it, and a close still asks.
        assert lines(s, ".apps") == [] and allowed(s) == []
        assert c.ask(2, "marks", pid=1)["error"]["code"] == "declined"
        assert c.ask(3, "marks", pid=1, meant=True, caller="Claude")["error"]["code"] == "declined"
        assert c.ask(4, "close", app="Calculator", meant=True)["error"]["code"] == "bad_request"
        # It says nothing about a risky action.
        assert press(c, 5, "Send").read()["error"]["code"] == "declined" and c.ask(6, "press", pid=1, names=["Send"], meant=True)["error"]["code"] == "declined"
        save(s, "settings.json", {"blocked_apps": ["test.Fake"]})
        assert c.ask(7, "marks", pid=1, meant=True)["error"]["code"] == "blocked_app" and not c.ask(7, "front")["front"]["allowed"]
        os.remove(s.home + "/settings.json")
        # Only the voice app hears the user.
        open(s.log + ".no-voice", "w").close()
        c = s.client()
        assert c.ask(8, "marks", pid=1, meant=True)["error"]["code"] == "declined"
        os.remove(s.log + ".no-voice")
        assert c.ask(9, "marks", pid=1, meant=True)["error"]["code"] == "declined"
    with_env(no, FAKE_APP_ANSWER="no")

    def said(s):
        open(s.log + ".no-voice", "w").close()
        c = s.client()
        assert not c.ask(4, "front")["front"]["allowed"]
        assert c.ask(1, "keys", pid=1, keys=["return"], said=True)["error"]["code"] == "declined"
        assert c.ask(2, "visit", url="https://a.com/", said=True)["error"]["code"] == "declined"
        # Another program could take a picture of the screen this way.
        for name in ("screenshot", "volume 50"): assert c.ask(3, "mac", name=name)["error"]["code"] == "refused"
        assert not any(l.startswith("mac:") for l in s.presses())
        assert c.ask(3, "answer", on=True)["error"]["code"] == "refused"
        assert c.ask(5, "hit", pid=1, number=1, name="Send", said=True)["error"]["code"] == "declined"
    said(s)


def test_a_spoken_answer(s):
    helper = s.dir + "/helper"
    with open(helper, "w") as f:
        f.write("#!/bin/sh\nread -r line\necho open\nexec sleep 60\n")
    os.chmod(helper, 0o700)

    def run(s):
        save(s, "allowed-apps.json", [FAKE])
        voice = s.client()
        for on, code in ((True, "ok"), (False, "declined")):
            c = s.client()
            # One from before the question does not count, and one that comes too early neither.
            assert voice.ask(1, "answer", on=True)["ok"]
            c.send(1, "press", pid=1, names=["Send"], questions=True)
            assert c.read()["question"] == "open"
            time.sleep(0.3)
            assert voice.ask(2, "answer", on=True)["ok"]
            time.sleep(1.2)
            assert s.presses().count("Send") == (not on)
            assert voice.ask(3, "answer", on=on)["ok"] and c.read()["question"] == "closed"
            r = c.read()
            assert (r["error"]["code"] if not r["ok"] else "ok") == code, r
        # A question for an assistant takes no spoken answer.
        c = s.client()
        c.send(1, "press", pid=1, names=["Send"], questions=True, caller="Claude")
        assert c.read()["question"] == "open"
        time.sleep(1.3)
        assert voice.ask(4, "answer", on=True)["ok"]
        time.sleep(0.2)
        assert s.presses().count("Send") == 1
        s.client().ask(1, "stop")
    asking = Server(FAKE_HELPER=helper)
    try:
        run(asking)
    finally:
        asking.end()


def test_the_question_window(s):
    """A script stands in for question/main.swift. Only "open" and then "yes" is a Yes, and nothing else."""
    helper, seen = s.dir + "/helper", s.dir + "/seen"

    def shows(script):
        with open(helper, "w") as f:
            f.write(f"#!/bin/sh\necho $$ >> {seen}.pid; echo \"$*\" >> {seen}.args; read -r line; printf '%s\\n' \"$line\" >> {seen}\n{script}\n")
        os.chmod(helper, 0o700)

    def run(s):
        for script, code in [("echo open; echo yes", "ok"), ("echo open; echo no", "declined"), ("echo open", "declined"), ("echo yes", "declined"), ("", "declined"),
                             ("echo open; echo yes; echo more", "declined"), ("echo open; printf yes", "declined"), ("echo open; echo no; echo yes", "declined"),
                             ("echo open; exit 3", "declined"), ("echo open; yes", "declined")]:
            shows(script)
            r = press(s.client(), 1, "Send").read()
            assert (r["error"]["code"] if not r["ok"] else "ok") == code, (script, r)
        first = json.loads(open(seen).readline())
        assert "Fake" in first["question"] and set(first) == {"question", "detail"}, first
        # The text is not in the arguments, where every user of the Mac can read it.
        assert open(seen + ".args").read().strip() == ""
        # A stop closes the window.
        shows("echo open; exec sleep 60")
        c = s.client()
        c.send(1, "task"), press(c, 2, "Send")
        assert c.read()["question"] == "open"
        time.sleep(0.3)
        s.client().send(1, "stop")
        assert [c.read().get("error", {}).get("code"), c.read().get("error", {}).get("code")] == ["stopped", "stopped"]
        pid = int(open(seen + ".pid").read().split()[-1])
        for _ in range(100):
            if not os.path.exists(f"/proc/{pid}") and subprocess.run(["ps", "-p", str(pid)], capture_output=True).returncode:
                break
            time.sleep(0.02)
        else:
            raise AssertionError("the window is still open")
        os.remove(helper)
        assert press(s.client(), 1, "Send").read()["error"]["code"] == "declined"
    asking = Server(FAKE_HELPER=helper)
    try:
        run(asking)
    finally:
        asking.end()


def test_a_request_hears_of_its_own_question(s):
    c, other = s.client(), s.client()
    assert "questions" in c.ask(1, "ping")["features"]
    assert press(other, 1, "a").read()["ok"]
    c.send(2, "press", pid=1, names=["Send"], questions=True)
    got = [c.read() for _ in range(3)]
    assert got[:2] == [{"id": 2, "ok": True, "question": "open"}, {"id": 2, "ok": True, "question": "closed"}] and got[2]["error"]["code"] == "declined", got
    # Without a question, there is only the reply.
    c.send(3, "press", pid=1, names=["b"], questions=True)
    assert c.read() == {"id": 3, "ok": True, "pressed": 1}
    assert c.ask(4, "stop", questions=True)["error"]["code"] == "bad_request"


def test_a_watch_hears_the_place_of_each_action(s):
    assert "watch" in s.client().ask(1, "ping")["features"]
    w, c = s.client(), s.client()
    # The question about the app comes first.
    assert c.ask(1, "list", pid=1)["ok"]
    assert w.ask(5, "watch") == {"id": 5, "ok": True} and w.ask(6, "watch")["error"]["code"] == "bad_request"
    # It comes while the action runs, and not after it. The reply to the action is not longer.
    press(c, 2, "ab", "slow")
    def place(x):
        return {"id": 5, "ok": True, "place": {"x": x, "y": 2.5, "width": 30, "height": 20}}
    assert w.read() == place(2) and w.read() == place(4) and s.presses() == ["ab"]
    assert c.read() == {"id": 2, "ok": True, "pressed": 2}
    # A list and an act that changes nothing have no place. A stop does not end a watch.
    assert c.ask(3, "list", pid=1)["ok"] and c.ask(4, "set", pid=1, name="already", on=True)["ok"]
    assert c.ask(5, "stop")["ok"] and c.ask(6, "type", pid=1, name="field", text="private")["ok"]
    assert w.read() == place(5)
    # Without a watcher, all goes on as before.
    w.close()
    assert press(c, 7, "a").read()["ok"]


def test_menus(s):
    assert s.client().ask(1, "menus", pid=1) == {"id": 1, "ok": True, "controls": []}
    assert s.client().ask(1, "menus")["error"]["code"] == "bad_request"


if __name__ != "__main__":
    sys.argv[1:] = ["no test, only the helpers"]
wanted = sys.argv[1:]
failed = 0
for name, test in [(n, f) for n, f in globals().items() if n.startswith("test_")]:
    if wanted and name not in wanted:
        continue
    s = Server()
    try:
        test(s)
        assert s.p.poll() is not None or s.client().ask(1, "ping")["ok"]
        print(f"ok   {name}")
    except Exception as e:
        failed += 1
        print(f"FAIL {name}: {type(e).__name__} {e} (server exit {s.p.poll()})")
    s.end()
if __name__ == "__main__":
    sys.exit(failed > 0)

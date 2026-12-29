#!/usr/bin/env python3
"""Times the background app against run.sh from an older build, with Calculator.
Usage: bench_background.py OLD_FOLDER [RUNS]

"old" is run.sh in OLD_FOLDER. "client" is build/blood-drive here. "socket" is one open
connection. They take turns, so a change in the Mac's speed affects all. Calculator must be
open, the screen unlocked, and nobody may use Calculator. Every timed run is checked. Raw
milliseconds go to docs/bench-background.json.
"""
import atexit, json, math, os, random, socket, statistics, subprocess, sys, tempfile, time

here = os.path.dirname(os.path.abspath(__file__))
old, tool = os.path.join(os.path.abspath(sys.argv[1]), "run.sh"), os.path.join(here, "build/blood-drive")
runs = int(sys.argv[2]) if len(sys.argv) > 2 else 30
pid = int(subprocess.run(["pgrep", "-x", "Calculator"], capture_output=True, text=True).stdout.split()[0])
# A folder of its own, so this never meets a server that someone uses.
home = tempfile.mkdtemp(prefix="bdb") + "/h"
env = {**os.environ, "BLOOD_DRIVE_DIR": home}
samples, failures = {}, []
atexit.register(subprocess.run, [tool, "quit"], env=env, capture_output=True)


def ms(start):
    return (time.perf_counter_ns() - start) / 1e6


def load():
    """The load average, and the CPU percent of the five busiest processes. Only Calculator and Blood Drive get
    their names, because the file is public."""
    out = subprocess.run(["ps", "-Aceo", "pcpu=,comm=", "-r"], capture_output=True, text=True).stdout
    return {"load_average": [round(x, 2) for x in os.getloadavg()],
            "busiest": [f"{cpu} {name if name in ('Calculator', 'blood_drive', 'blood-drive') else 'other'}"
                        for cpu, name in (l.split(None, 1) for l in out.splitlines()[:5])]}


def add(step, way, value):
    samples.setdefault(step, {}).setdefault(way, []).append(value)


class Socket:
    def __init__(self):
        self.s = socket.socket(socket.AF_UNIX)
        self.s.connect(home + "/control.sock")
        self.f = self.s.makefile("rb")

    def send(self, op, **more):
        self.s.sendall(json.dumps({"id": 1, "op": op, **more}).encode() + b"\n")

    def ask(self, op, **more):
        self.send(op, **more)
        return json.loads(self.f.readline())


def command(program, *args):
    start = time.perf_counter_ns()
    p = subprocess.run([program, *args], env=env, capture_output=True, text=True)
    return ms(start), p.returncode, p.stdout


def press(way, *names):
    if way == "socket":
        start = time.perf_counter_ns()
        r = link.ask("press", pid=pid, names=list(names))
        return ms(start), r["ok"] and r["pressed"] == len(names)
    took, code, out = command(old if way == "old" else tool, str(pid), "press", *names)
    return took, code == 0 and out == "".join(f"pressed {n}\n" for n in names)


def listing(way):
    if way == "socket":
        start = time.perf_counter_ns()
        r = link.ask("list", pid=pid)
        return ms(start), [f"{c['depth']} {c['role']} {c['name']}" for c in r.get("controls", [])]
    took, _, out = command(old if way == "old" else tool, str(pid))
    return took, out.splitlines()


def display():
    line = next((l for l in listing("socket")[1] if "InputView" in l), "")
    return "".join(c for c in line.split("value:")[-1] if c in "0123456789×")


def clear():
    for name in ("Clear", "All Clear"):
        link.ask("press", pid=pid, names=[name])


def server():
    out = subprocess.run(["ps", "-axo", "pid=,rss=,time=,command="], capture_output=True, text=True).stdout
    line = next(l for l in out.splitlines() if l.endswith("blood_drive serve") and here in l)
    number, rss, spent = line.split()[:3]
    minutes, seconds = spent.rsplit(":", 1)
    return int(rss), int(minutes.split(":")[-1]) * 60 + float(seconds)


before = load()
# Cold: no background app, so the client also starts it.
for _ in range(runs):
    command(tool, "quit")
    time.sleep(0.05)
    took, code, out = command(tool, str(pid))
    if code or "AXButton Equals" not in out:
        sys.exit("Calculator has no window that can be read, or the screen is locked. Nothing was timed."
                 ) if not samples else failures.append(f"cold start: exit {code}")
    else:
        add("cold start and list", "client", took)

link = Socket()
controls = statistics.mode(len(listing("socket")[1]) for _ in range(5))
ways = ["old", "client", "socket"]
for i in range(runs):
    for way in ways[i % 3:] + ways[:i % 3]:
        took, lines = listing(way)
        if len(lines) == controls and any(l.endswith("AXButton Equals") for l in lines):
            add("list", way, took)
        else:
            failures.append(f"{way}, list: {len(lines)} controls, not {controls}")

last = None
clear()
for i in range(runs):
    for way in ways[i % 3:] + ways[:i % 3]:
        clear()
        digit = str(random.randint(1, 9))
        took, ok = press(way, digit)
        shown = display()
        if ok and shown == digit:
            add("one press", way, took)
        else:
            failures.append(f"{way}, press {digit}: ok {ok}, display {shown!r}")
        clear()
        a, b = random.randint(2, 9), random.randint(2, 9)
        while a * b == last:
            b = random.randint(2, 9)
        last = a * b
        took, ok = press(way, str(a), "Multiply", str(b), "Equals")
        shown = display()
        if ok and shown == str(last):
            add("one sum, four presses", way, took)
        else:
            failures.append(f"{way}, {a} x {b}: ok {ok}, display {shown!r}")

# Stop: one connection presses many buttons and has more waiting. Another sends stop.
for i in range(runs):
    clear()
    busy = Socket()
    busy.send("press", pid=pid, names=["1", "Delete"] * 100)
    for _ in range(100):
        busy.send("press", pid=pid, names=["9"])
    time.sleep(random.uniform(0.05, 0.15))
    if i % 2:
        start = time.perf_counter_ns()
        r = link.ask("stop")
        took, ok = ms(start), r["ok"] and r["cancelled"] == 100
    else:
        took, code, out = command(tool, "stop")
        ok = code == 0 and "100 waiting" in out
    after = display()
    time.sleep(0.05)
    replies = [json.loads(busy.f.readline()) for _ in range(101)]
    if ok and "9" not in after and display() == after and all(r["error"]["code"] == "stopped" for r in replies):
        add("stop, 101 requests open", "socket" if i % 2 else "client", took)
    else:
        failures.append(f"stop {i}: ok {ok}, display {after!r} then {display()!r}")
    busy.s.close()
clear()

after_runs = load()
rss, spent = server()
time.sleep(10)
rss, later = server()
idle = {"seconds": 10, "cpu_seconds": round(later - spent, 2), "rss_kb": rss}

with open(os.path.join(here, "docs/bench-background.json"), "w") as f:
    json.dump({"controls": controls, "failures": failures, "idle": idle, "before": before, "after": after_runs, "samples_ms": samples}, f)
print("| Step | Way | Runs | Median ms | p95 ms |\n|---|---|---|---|---|")
for step, by in samples.items():
    for way, v in by.items():
        print(f"| {step} | {way} | {len(v)} | {statistics.median(v):.1f} | {sorted(v)[math.ceil(0.95 * len(v)) - 1]:.1f} |")
print(f"\nIdle: {idle}. Controls: {controls}. Wrong or failed: {len(failures)}.")
print(f"Before: {before}\nAfter: {after_runs}")
print("\n".join(failures))

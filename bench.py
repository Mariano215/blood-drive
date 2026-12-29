#!/usr/bin/env python3
"""Times two builds of Blood Drive against Calculator. Usage: bench.py OLD_FOLDER [RUNS]

Compares the build in OLD_FOLDER with the build beside this file. Runs of the two alternate,
so a change in the Mac's speed affects both. Calculator must be open, and nobody may use it.
Every timed run is checked, and wrong results are counted. Raw milliseconds go to
docs/bench.json.
"""
import json, math, os, random, statistics, subprocess, sys, time

here = os.path.dirname(os.path.abspath(__file__))
folders = {"old": os.path.abspath(sys.argv[1]), "new": here}
runs = int(sys.argv[2]) if len(sys.argv) > 2 else 30
pid = subprocess.run(["pgrep", "-x", "Calculator"], capture_output=True, text=True).stdout.split()[0]
samples, failures = {}, []


def call(build, *args, program="run.sh"):
    start = time.perf_counter_ns()
    p = subprocess.run([os.path.join(folders[build], program), *args], capture_output=True, text=True,
                       env={**os.environ, "BLOOD_DRIVE_TIMING": "1"})
    wall = (time.perf_counter_ns() - start) / 1e6
    steps = [(l.split()[1], int(l.split()[2]) / 1e6) for l in p.stderr.splitlines() if l.startswith("time ")]
    return p, wall, steps


def add(step, build, ms):
    samples.setdefault(step, {"old": [], "new": []})[build].append(ms)


def fail(build, what, p):
    failures.append(f"{build}, {what}: exit {p.returncode}, {(p.stdout[-200:] + p.stderr[-200:])!r}")


def clear():
    # The button is "Clear" while a number is being typed, then "All Clear".
    for name in ("Clear", "All Clear"):
        call("new", pid, "press", name)


def display():
    p, _, _ = call("new", pid)
    line = next((l for l in p.stdout.splitlines() if "InputView" in l), "")
    return "".join(c for c in line.split("value:")[-1] if c in "0123456789×")


def turns(i):
    return ("old", "new") if i % 2 else ("new", "old")


def sums():
    # A new product each time, so an old result on the display can't pass as a new one.
    last = None
    while True:
        a, b = random.randint(2, 9), random.randint(2, 9)
        if a * b != last:
            last = a * b
            yield [str(a), "Multiply", str(b), "Equals"], str(last)


program = "build/Blood Drive.app/Contents/MacOS/blood_drive"
for i in range(runs):
    for build in turns(i):
        # The app refuses these arguments at once, so this is start and exit only.
        for step, path in (("launch only, run.sh", "run.sh"), ("launch only, program alone", program)):
            p, wall, _ = call(build, "abc", program=path)
            add(step, build, wall) if p.returncode == 2 else fail(build, step, p)

# The usual control count is the right one. The first listing after a pause can differ.
controls = statistics.mode(len(call("new", pid)[0].stdout.splitlines()) for _ in range(5))
for i in range(runs):
    for build in turns(i):
        p, wall, steps = call(build, pid)
        lines = p.stdout.splitlines()
        if p.returncode or len(lines) != controls or not any(l.endswith("AXButton Equals") for l in lines):
            fail(build, f"list, {len(lines)} controls", p)
            continue
        add("list, whole run", build, wall)
        for step, ms in steps:
            add(f"list, in process: {step}", build, ms)

clear()
work = sums()
for i in range(runs):
    for build in turns(i):
        keys, product = next(work)
        total, ok = 0, True
        for key in keys:
            p, wall, steps = call(build, pid, "press", key)
            total += wall
            if p.returncode or p.stdout != f"pressed {key}\n":
                fail(build, f"press {key}", p)
                ok = False
                continue
            add("one press, whole run", build, wall)
            for step, ms in steps:
                add(f"one press, in process: {step}", build, ms)
        shown = display()
        if ok and shown == product:
            add("one sum", build, total)
        else:
            failures.append(f"{build}, {keys} in four runs: display read {shown!r}")
            clear()
    # Only the new build can do a whole sum in one run.
    keys, product = next(work)
    p, wall, steps = call("new", pid, "press", *keys)
    shown = display()
    if p.returncode or shown != product:
        fail("new", f"{keys} in one run, display {shown!r}", p)
        clear()
        continue
    add("one sum, one run", "new", wall)
    for n, ms in enumerate(ms for step, ms in steps if step == "press"):
        add(f"one sum, one run, in process: press {n + 1}", "new", ms)


def show(v):
    if not v:
        return "| | | "
    return f"| {len(v)} | {statistics.median(v):.1f} | {sorted(v)[math.ceil(0.95 * len(v)) - 1]:.1f} "


with open(os.path.join(here, "docs/bench.json"), "w") as f:
    json.dump({"controls": controls, "failures": failures, "samples_ms": samples}, f)
print("| Step | Old runs | Median ms | p95 ms | New runs | Median ms | p95 ms |\n|---|---|---|---|---|---|---|")
for step, v in samples.items():
    print(f"| {step} {show(v['old'])}{show(v['new'])}|")
print(f"\nFailures: {len(failures)}. Controls in the window: {controls}.")
print("\n".join(failures))

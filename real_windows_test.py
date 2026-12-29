#!/usr/bin/env python3
"""Checks the question windows and the never-touch list in real apps, together with a person.
Run ./real_windows_test.py [PATH OF BloodVoice] after build.sh. It takes about three minutes.
Put the name of an iPhone app on this Mac in PHONE_APP. Without it, the iPhone part is skipped.

It shows up to four questions, and says before each one what to click. The build must have the Accessibility
permission, so sign it like the one that has it. Calculator and the iPhone app must not be open.
It uses a folder of its own, leaves a running Blood Drive alone, and quits only what it started.
It presses only number keys in Calculator, and only if you click Yes where it says No.
"""
import json, os, plistlib, shutil, signal, socket, subprocess, sys, tempfile, time

here = os.path.dirname(os.path.abspath(__file__))
app = os.path.join(here, "build/Blood Drive.app")
voice = sys.argv[1] if len(sys.argv) > 1 else ""
PHONE = os.environ.get("PHONE_APP", "")
CALCULATOR = "/System/Applications/Calculator.app/Contents/MacOS/Calculator"
FINDER = "/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"
tmp = os.path.realpath(tempfile.mkdtemp(prefix="bd-windows-"))
home = tmp + "/h"
results, started = [], []


def ask(op, **more):
    if plistlib.loads(subprocess.run(["ioreg", "-n", "Root", "-d1", "-a"], capture_output=True).stdout).get("IOConsoleLocked"):
        sys.exit("The screen is locked, so the test stopped.")
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(300)
        s.connect(home + "/control.sock")
        s.sendall(json.dumps({"id": 1, "op": op, **more}).encode() + b"\n")
        return json.loads(s.makefile("rb").readline())


def code(r):
    return "ok" if r["ok"] else r["error"]["code"]


def last():
    """What the action log says about the last request, also if the user was asked."""
    return ask("report", about="actions", last=1)["report"]["actions"][0]


def check(what, ok, got=""):
    results.append(bool(ok))
    print(f"{'ok  ' if ok else 'FAIL'} {what}" + ("" if ok else f" (got {got})"), flush=True)


def person(question):
    check(question, input(f"     {question} [y/n] ").strip().lower() == "y", "no")


def window(number, shows, click, then):
    print(f"\nWINDOW {number} of {4 if PHONE else 3}\n  It shows:  {shows}\n  Click:     {click}\n  Then:      {then}")
    input("  Press Return here when you are ready. ")


def pids(program):
    out = subprocess.run(["ps", "-axo", "pid=,comm="], capture_output=True, text=True).stdout
    return [int(l.split(None, 1)[0]) for l in out.splitlines() if l.split(None, 1)[1] == program]


def settings(**values):
    with open(home + "/settings.json", "w") as f:
        json.dump(values, f)


def main():
    phone = f"/Applications/{PHONE}.app" if PHONE else ""
    if pids(CALCULATOR) or phone and all_in(phone):
        sys.exit(f"Calculator{PHONE and ' or ' + PHONE} is open. Close it first.")
    # Finder is allowed here in advance, so the permission can be tested without a window.
    os.mkdir(home, 0o700)
    with open(home + "/allowed-apps.json", "w") as f:
        json.dump([{"program": FINDER, "bundle_id": "com.apple.finder"}], f)
    subprocess.run(["open", "-g", "-n", app, "--env", "BLOOD_DRIVE_DIR=" + home, "--args", "serve"], check=True)
    for _ in range(200):
        if os.path.exists(home + "/control.sock"):
            break
        time.sleep(0.05)
    r = ask("list", pid=pids(FINDER)[0])
    if code(r) == "not_trusted":
        sys.exit("This build does not have the Accessibility permission. Sign it like the one that has it. No window was shown.")

    print("\nFirst without a window: apps that are never touched.")
    for name in ("Passwords", "System Settings", "Terminal", "Automator", "Shortcuts"):
        r = ask("open", app=name)
        check(f"{name} is refused without a question", code(r) == "blocked_app" and "app_answer" not in last(), code(r))

    window(1, "Allow Blood Drive to use “Calculator”?", "first look which button is the default, then click No", "Calculator must stay closed")
    r = ask("open", app="Calculator")
    check("No is a No, and Calculator stays closed", code(r) == "declined" and not pids(CALCULATOR), code(r))
    person("Was No the default button, and could you read the whole text?")

    window(2, "the same question again, because No counts only once", "Yes", "Calculator opens")
    r = ask("open", app="Calculator")
    pid = r.get("pid")
    # Also an app that opened too late for an answer. It was closed before.
    started.extend(pids(CALCULATOR))
    check("Calculator opens after Yes", code(r) == "ok", code(r))
    if pid:
        r = ask("list", pid=pid)
        check("The second use does not ask", code(r) == "ok" and "app_answer" not in last(), code(r))
        settings(confirm="every")
        # Different names one after the other, because the same ones become one part. Just under 1,500 bytes.
        names, size = [], len("It wants to .")
        while True:
            part = len(f"press the button “{len(names) % 9 + 1}”, then ".encode())
            if size + part > 1500:
                break
            size += part
            names.append(str(len(names) % 9 + 1))
        window(3, f"the longest question there is, with {len(names)} number keys", "No. If you can't see the buttons, stop this script with Control-C", "Calculator must not change")
        r = ask("press", pid=pid, names=names)
        check("The long question is a No, and no key is pressed", code(r) == "declined" and r["pressed"] == 0, r)
        person("Did you see both buttons, No and Yes, and the end of the text?")
        settings()

    print("\nWithout a window: the voice app and its Settings window.")
    running = [int(p) for p in subprocess.run(["pgrep", "-x", "BloodVoice"], capture_output=True, text=True).stdout.split()]
    if not running and voice:
        p = subprocess.Popen([voice, "window"], env={**os.environ, "BLOOD_DRIVE_DIR": home}, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        started.append(p.pid)
        time.sleep(3)
        running = [p.pid] if p.poll() is None else []
    if running:
        r = ask("list", pid=running[0])
        check("The voice app is refused without a question", code(r) == "own_window" and "app_answer" not in last(), code(r))
    else:
        print("SKIP the voice app does not run. Start it, or give the path of BloodVoice.")

    if not phone:
        return print("SKIP the iPhone app. Put the name of one in PHONE_APP to test it.")
    if not os.path.exists(phone):
        return print(f"SKIP {PHONE} is not installed. Name another iPhone app in PHONE_APP.")
    window(4, f"Allow Blood Drive to use “{PHONE}”?", "Yes", "the iPhone app opens")
    r = ask("open", app=PHONE)
    started.extend(all_in(phone))
    check("The iPhone app opens after Yes", code(r) == "ok", code(r))
    if r.get("pid"):
        r = ask("list", pid=r["pid"])
        check("The iPhone app does not ask again", "app_answer" not in last() and code(r) in ("ok", "no_window"), code(r))


def all_in(bundle):
    """macOS runs an iPhone app from another folder, so only the end of the path is the same."""
    inner = "/Wrapper/" + os.path.basename(os.path.realpath(bundle + "/WrappedBundle")) + "/"
    out = subprocess.run(["ps", "-axo", "pid=,comm="], capture_output=True, text=True).stdout
    return [int(l.split(None, 1)[0]) for l in out.splitlines() if l.split(None, 1)[1].startswith(bundle + "/") or inner in l]


try:
    main()
finally:
    for pid in started:
        try:
            os.kill(pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
    if os.path.exists(home + "/control.sock"):
        subprocess.run([os.path.join(here, "build/blood-drive"), "quit"], env={**os.environ, "BLOOD_DRIVE_DIR": home}, capture_output=True)
    shutil.rmtree(tmp)
print(f"\n{sum(results)} of {len(results)} checks passed.")
sys.exit(not all(results))

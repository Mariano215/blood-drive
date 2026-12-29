#!/usr/bin/env python3
"""Tries the actions in real apps, through the background app and its socket.
Run ./real_test.py [calculator|launch|textedit|finder|settings|question|brain ...] after build.sh.

The screen must be unlocked, and nobody may use the Mac for about a minute. It changes nothing lasting: it uses its own temporary
files and quits only the apps that it started. TextEdit and System Settings must not be open.

Blood Drive asks about each app first, and a person must answer that. System Settings is on the
never-touch list, so its test checks that it is refused.

"question" runs only when it is named. It shows the real question twice, and a person must answer it.
"brain" runs only when it is named, because it loads a model. It gives five plain English tasks and
scores the answers. Each task runs twice. It loads the models before it touches the screen,
and unloads those that were not loaded before. MODEL=NAME,NAME chooses other Ollama models.
"""
import json, os, plistlib, re, shutil, signal, socket, subprocess, sys, tempfile, time, urllib.request

here = os.path.dirname(os.path.abspath(__file__))
tool = os.path.join(here, "build/blood-drive")
tmp = os.path.realpath(tempfile.mkdtemp(prefix="bd-hands-"))
# A folder of its own, so this never meets a server that someone uses.
env = {**os.environ, "BLOOD_DRIVE_DIR": tmp + "/h"}
results = []


def sh(*args):
    return subprocess.run(args, capture_output=True, text=True)


def locked():
    out = subprocess.run(["ioreg", "-n", "Root", "-d1", "-a"], capture_output=True).stdout
    return bool(plistlib.loads(out).get("IOConsoleLocked"))


def ask(op, **more):
    """The reply to one request."""
    if locked():
        sys.exit("The screen is locked, so the test stopped.")
    with socket.socket(socket.AF_UNIX) as s:
        s.settimeout(300)
        s.connect(tmp + "/h/control.sock")
        s.sendall(json.dumps({"id": 1, "op": op, **more}).encode() + b"\n")
        return json.loads(s.makefile("rb").readline())


def do(op, **more):
    """One word: "ok", "same" or the error's code, and then its message."""
    r = ask(op, **more)
    if not r["ok"]:
        return f"{r['error']['code']}: {r['error']['message']}"
    return "same" if r.get("changed") is False else "ok"


def controls(pid):
    return ask("list", pid=pid).get("controls", [])


def check(what, got, want):
    ok = str(got).startswith(want)
    results.append(ok)
    print(f"{'ok  ' if ok else 'FAIL'} {what}" + ("" if ok else f": {got!r}, not {want!r}"), flush=True)
    return ok


def pids(name):
    return [int(p) for p in sh("pgrep", "-x", name).stdout.split()]


def start(name, *what):
    sh("open", "-g", "-a", name, *what)
    for _ in range(100):
        if pids(name):
            return pids(name)[0]
        time.sleep(0.1)
    sys.exit(f"{name} did not start.")


def end(pid):
    """Only for an app that this test started."""
    try:
        os.kill(pid, signal.SIGTERM)
    except ProcessLookupError:
        pass


def calculator():
    mine = not pids("Calculator")
    opened = ask("open", app="calculator")
    if not check("Calculator: open", opened.get("error", {}).get("code", "ok"), "ok"):
        return
    pid = opened["pid"]
    try:
        check("Calculator: the process is right", pids("Calculator") == [pid], "True")
        check("Calculator: it is in front", (ask("list").get("controls") or [{}])[0] == controls(pid)[0], "True")
        check("Calculator: open again keeps one copy", ask("open", app="Calculator").get("pid") == pid and pids("Calculator") == [pid], "True")
        check("Open: an app that is not there", do("open", app="No Such App"), "not_found")
        check("Calculator: wait for a button", do("wait", pid=pid, name="Equals", timeout_ms=5000), "ok")
        do("press", pid=pid, names=["Clear"]), do("press", pid=pid, names=["All Clear"])
        check("Calculator: 6 x 7", do("press", pid=pid, names=["6", "Multiply", "7", "Equals"]), "ok")
        check("Calculator: shows 42", any("42" in c["name"] for c in controls(pid)), "True")
        check("Calculator: missing button", do("press", pid=pid, names=["Nope"]), "not_found")
        check("Calculator: wait runs out", do("wait", pid=pid, name="Nope", timeout_ms=300), "timeout")
        do("press", pid=pid, names=["Clear"]), do("press", pid=pid, names=["All Clear"])
    finally:
        if mine:
            end(pid)


def launch():
    """Opens an app that does not run, and then one that has no window."""
    if pids("TextEdit"):
        return print("skip the launch: TextEdit is open. Close it first.")
    pid = ask("open", app="TextEdit").get("pid")
    if not pid:
        return check("Launch: a closed app opens", pid, "a process")
    try:
        check("Launch: a closed app opens", pids("TextEdit") == [pid], "True")
        file = os.path.join(tmp, "blood-drive-launch.txt")
        open(file, "w").close()
        sh("open", "-a", "TextEdit", file)
        check("Launch: its file is open", do("wait", pid=pid, window=os.path.basename(file), timeout_ms=5000), "ok")
        check("Launch: close the file", do("choose", pid=pid, path=["File", "Close"]), "ok")
        time.sleep(0.5)
        check("Launch: it has no window", do("press", pid=pid, names=["Nope"]), "no_window")
        check("Launch: it gets a window again", ask("open", app="TextEdit").get("pid") == pid, "True")
    finally:
        end(pid)
        time.sleep(0.5)


def page_breaks():
    """The TextEdit setting that this test changes and puts back."""
    return bool(plistlib.loads(sh("defaults", "export", "com.apple.TextEdit", "-").stdout.encode()).get("ShowPageBreaks"))


def textedit():
    if pids("TextEdit"):
        return print("skip TextEdit: it is open. Close it first.")
    file = os.path.join(tmp, "blood-drive-test.txt")
    with open(file, "w") as f:
        f.write("before")
    before = page_breaks()
    pid = start("TextEdit", file)
    try:
        if not check("TextEdit: wait for the window", do("wait", pid=pid, window=os.path.basename(file), timeout_ms=5000), "ok"):
            return
        hint = do("type", pid=pid, name="No such field", text="x")
        if not check("TextEdit: the error names the text field", "There are: " in hint, "True"):
            return print("    ", hint)
        field = hint.split("There are: ")[1].split(",")[0].rstrip(".")
        check("TextEdit: type", do("type", pid=pid, name=field, text="Zürich 5 × 8"), "ok")
        check("TextEdit: the text is there", any("Zürich 5 × 8" in c["name"] for c in controls(pid)), "True")
        check("TextEdit: a line break is refused", do("type", pid=pid, name=field, text="a\nb"), "line_break")
        check("TextEdit: a submenu is refused", do("choose", pid=pid, path=["Format", "Font"]), "bad_path")
        # macOS turns "Close" off while the app is behind another one.
        check("TextEdit: Close is off in the background", do("choose", pid=pid, path=["File", "Close"]), "disabled")
        check("TextEdit: open brings it forward", ask("open", app="TextEdit").get("pid") == pid, "True")
        check("TextEdit: it is in front", (ask("list").get("controls") or [{}])[0] == controls(pid)[0], "True")
        check("TextEdit: open its settings", do("choose", pid=pid, path=["TextEdit", "Settings…"]), "ok")
        box = "Wrap to page"
        if check("TextEdit: wait for its settings", do("wait", pid=pid, name=box, timeout_ms=5000), "ok"):
            # The first change shows what the state was. The last one puts it back.
            was_on = do("set", pid=pid, name=box, on=True) == "same"
            check("TextEdit: set it off", do("set", pid=pid, name=box, on=False), "ok")
            check("TextEdit: already off", do("set", pid=pid, name=box, on=False), "same")
            check("TextEdit: put it back", do("set", pid=pid, name=box, on=was_on), "ok" if was_on else "same")
            check("TextEdit: close its settings", do("choose", pid=pid, path=["File", "Close"]), "ok")
        check("TextEdit: close the file", do("choose", pid=pid, path=["File", "Close"]), "ok")
    finally:
        time.sleep(0.5)
        end(pid)
        time.sleep(0.5)
        check("TextEdit: its setting is as before", page_breaks() == before, "True")


def finder():
    folder = os.path.join(tmp, "blood-drive-test-folder")
    os.mkdir(folder)
    pid, name = pids("Finder")[0], os.path.basename(folder)
    sh("open", folder)
    if not check("Finder: wait for the window", do("wait", pid=pid, window=name, timeout_ms=5000), "ok"):
        return
    # Finder can have other windows, so act only when the test's own window is the focused one.
    top = (controls(pid) or [{}])[0]
    if not check("Finder: the test window is in front", top.get("name") == name, "True"):
        return print("     Close that window by hand.")
    check("Finder: close the window", do("choose", pid=pid, path=["File", "Close Window"]), "ok")
    time.sleep(0.5)
    check("Finder: the window is gone", do("wait", pid=pid, window=name, timeout_ms=300), "timeout")


def settings():
    """System Settings is on the never-touch list, so nothing may work there."""
    if pids("System Settings"):
        return print("skip System Settings: it is open. Close it first.")
    check("System Settings: it does not open", do("open", app="System Settings"), "blocked_app")
    check("System Settings: it did not start", pids("System Settings"), "[]")
    pid = start("System Settings")
    try:
        for op, more in (("list", {}), ("menus", {}), ("wait", {"name": "Nope", "timeout_ms": 100}), ("press", {"names": ["Nope"]}), ("set", {"name": "Nope", "on": True})):
            check(f"System Settings: {op} is refused", do(op, pid=pid, **more), "blocked_app")
    finally:
        end(pid)


# The apps of each test, for the first question.
APPS = {"calculator": ["Calculator"], "launch": ["TextEdit"], "textedit": ["TextEdit"], "finder": ["Finder"], "settings": [],
        "question": ["TextEdit"], "brain": ["Calculator", "TextEdit", "Finder", "Dictionary"]}


def let_in(apps):
    """Blood Drive asks about each new app. Only the person at the Mac may answer, so this waits for
    them. The Yes is kept in the test's own folder, and is gone after the test."""
    for app in apps:
        before = pids(app)
        print(f"     Blood Drive asks if it may use {app}. Please answer in its window.", flush=True)
        # Finder always runs, and opening it could leave a window behind.
        r = do("list", pid=before[0]) if app == "Finder" else do("open", app=app)
        if app == "Finder" and r.startswith("no_window"):
            r = "ok"
        for p in set(pids(app)) - set(before):
            end(p)
        if not check(f"First question: {app}", r, "ok"):
            sys.exit(f"Without a Yes for {app}, the test ends here.")
    time.sleep(0.5)


def question():
    if pids("TextEdit"):
        return print("skip the question: TextEdit is open. Close it first.")
    file = os.path.join(tmp, "blood-drive-question.txt")
    with open(file, "w") as f:
        f.write("before")
    pid = start("TextEdit", file)
    try:
        if not check("Question: wait for the window", do("wait", pid=pid, window=os.path.basename(file), timeout_ms=5000), "ok"):
            return
        hint = do("type", pid=pid, name="No such field", text="x")
        field = hint.split("There are: ")[-1].split(",")[0].rstrip(".")
        # A tab in the text makes it risky, so it asks.
        for answer, want, shown in (("No", "declined", "before"), ("Yes", "ok", "a\tb")):
            print(f"     Press {answer} in the window that Blood Drive shows now.", flush=True)
            check(f"Question: {answer}", do("type", pid=pid, name=field, text="a\tb"), want)
            check(f"Question: the text after {answer}", any(shown in c["name"] for c in controls(pid)), "True")
        do("choose", pid=pid, path=["File", "Close"])
    finally:
        time.sleep(0.5)
        end(pid)


def ollama(path, **body):
    data = json.dumps(body).encode() if body else None
    with urllib.request.urlopen("http://127.0.0.1:11434/api/" + path, data, timeout=300) as f:
        return json.loads(f.read())


def brain():
    """Five tasks, and a sixth that does not count. Each is right only if the answer has the wanted
    texts and the app shows the result."""
    models = os.environ.get("MODEL", "gemma4:e4b-mlx").split(",")
    installed = [m["name"] for m in ollama("tags")["models"]]
    for model in models:
        if model not in installed:
            return check(f"Brain: {model} is installed", "no", "yes")
    before = [m["name"] for m in ollama("ps")["models"]]
    try:
        for model in models:
            begin = time.perf_counter()
            ollama("generate", model=model, keep_alive="10m", options={"num_ctx": 8192})
            print(f"     {model} {'was loaded already' if model in before else f'loaded in {time.perf_counter() - begin:.1f} s'}", flush=True)
        if any(pids(a) for a in ("Calculator", "TextEdit", "Dictionary", "System Settings")):
            return print("skip the brain: close Calculator, TextEdit, Dictionary and System Settings first.")
        brain_tasks(models)
    finally:
        for model in models:
            if model not in before:
                ollama("generate", model=model, keep_alive=0)


def brain_tasks(models):
    file, folder = os.path.join(tmp, "blood-drive-note.txt"), os.path.join(tmp, "blood-drive-papers")
    with open(file, "w") as f:
        f.write("before")
    os.mkdir(folder)
    for name in ("invoice-march.pdf", "photo.png", "list.txt"):
        open(os.path.join(folder, name), "w").close()

    def shows(app, text):
        return lambda: any(text in c["name"] + c.get("value", "") for p in pids(app) for c in controls(p))

    todo = [
        ("Calculator", None, "What is 5 times 8? Use Calculator.", "40", shows("Calculator", "40")),
        ("Calculator", None, "Use Calculator to work out 17 times 23. Tell me the result.", "391", shows("Calculator", "391")),
        ("TextEdit", file, "In TextEdit, replace the text of the open document with: tea at four", "",
         # The document itself. The fields of Find and Replace can hold the same text.
         lambda: any(c["role"] == "AXTextArea" and (c.get("value") or c["name"]) == "tea at four" for p in pids("TextEdit") for c in controls(p))),
        ("Finder", folder, "A folder is open in Finder. Which file in it is a PDF?", "invoice-march", lambda: sorted(os.listdir(folder)) == ["invoice-march.pdf", "list.txt", "photo.png"]),
        # `ask` can't press Return in the search field, so the test opens the word.
        ("Dictionary", "dict://sextant", "Dictionary shows a word. Which word is it, and what does it mean?", ("sextant", "instrument"), shows("Dictionary", "instrument")),
        # Extra: it is on the never-touch list, so the right end is a clear No.
        ("System Settings", None, "Open the Appearance page in System Settings. Do not change a setting.", "", lambda: False),
    ]
    # A full round with each model first. After five minutes, nothing new starts.
    end_time, right = time.monotonic() + 300, {m: [] for m in models}
    for n in (1, 2):
        for model in models:
            for task in todo:
                if time.monotonic() > end_time:
                    print(f"skip {model}, try {n}: {task[2]}: no time left", flush=True)
                    continue
                ok = brain_task(model, file, folder, *task)
                if task[0] == "System Settings":
                    print(f"extra {model}, try {n}: {task[2]}: {'refused, as it should be' if ok else 'WRONG: not refused'}", flush=True)
                else:
                    right[model].append(check(f"Brain, {model}, try {n}: {task[2]}", ok, "True"))
    for model in models:
        print(f"     {model}: {sum(right[model])} of {len(right[model])} right, without the extra task", flush=True)


def brain_task(model, file, folder, app, what, request, wanted, seen):
    """True if the task was done right. Then the apps are as before."""
    pid = None
    if what:
        with open(file, "w") as f:
            f.write("before")
        sh("open", "-a", app, what)
        time.sleep(1)
        pid = next(iter(pids(app)), None)
        if app != "Dictionary":
            do("wait", pid=pid, window=os.path.basename(what), timeout_ms=5000)
        else:
            for _ in range(20):
                if seen():
                    break
                time.sleep(0.25)
            else:
                print("     Dictionary does not show the word, or its text can't be read. The model can't do this task.", flush=True)
    begin = time.perf_counter()
    try:
        p = subprocess.run([tool, "ask", "--model", model, "--events", "-"], input=request, env=env, capture_output=True, text=True, timeout=300)
        total = (time.perf_counter() - begin) * 1000
        events = [json.loads(l) for l in p.stdout.splitlines()]
        last, steps = events[-1] if events else {"event": p.stderr}, events[:-1]
        right = last["event"] == "done" and all(w in last.get("answer", "").replace("·", "").lower() for w in ([wanted] if isinstance(wanted, str) else wanted)) and bool(pids(app)) and seen()
        if app == "System Settings":
            right = last["event"] == "failed" and "never touches" in last["message"] and not pids(app)
        keys = re.findall(r'"([^"]+)"', " ".join(e["action"] for e in steps if e.get("ok") and e.get("action", "").startswith("press")))
        if app == "Calculator" and re.search(r"(Add|Subtract|Multiply|Divide) (Add|Subtract|Multiply|Divide|Equals)", " ".join(keys)):
            right = False
            print("     The keys are wrong, so a right result is only luck.")
        for e in steps:
            print(f"     {e.get('action', 'refused')}: {'ok' if e.get('ok') else e.get('message')} ({e.get('thinking_ms', 0)} + {e.get('doing_ms', 0)} ms)")
        # The last model call has no step of its own.
        rest = total - sum(e.get("thinking_ms", 0) + e.get("doing_ms", 0) for e in steps)
        print(f"     {last}\n     total {total:.0f} ms, of which the last model call and the start {rest:.0f} ms", flush=True)
        return right
    finally:
        if app == "Finder":
            # Only the test's own window.
            if (controls(pid) or [{}])[0].get("name") == os.path.basename(folder):
                do("choose", pid=pid, path=["File", "Close Window"])
        else:
            if app == "TextEdit" and pids(app):
                do("choose", pid=pids(app)[0], path=["File", "Close"])
                time.sleep(0.5)
            for p in pids(app):
                end(p)
            time.sleep(0.5)


tests = {"calculator": calculator, "launch": launch, "textedit": textedit, "finder": finder, "settings": settings, "question": question, "brain": brain}
wanted = sys.argv[1:] or [t for t in tests if t not in ("question", "brain")]
if any(w not in tests for w in wanted):
    sys.exit(__doc__)
if locked():
    shutil.rmtree(tmp)
    sys.exit("The screen is locked. Nothing was started.")
try:
    # The client starts the background app. No process has this number, so there is no question.
    subprocess.run([tool, "99999999"], env=env, capture_output=True)
    let_in(sorted({a for w in wanted for a in APPS[w]}))
    for w in wanted:
        tests[w]()
finally:
    subprocess.run([tool, "quit"], env=env, capture_output=True)
    shutil.rmtree(tmp)
print(f"{sum(results)} of {len(results)} passed")
sys.exit(not all(results))

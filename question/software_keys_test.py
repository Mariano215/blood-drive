#!/usr/bin/env python3
"""Checks that no program can answer the question window by keyboard, and that a person can.
Run ./question/software_keys_test.py after build.sh. With the word person after it, only the part with your own keyboard runs. THIS TAKES THE SCREEN AND THE KEYBOARD: don't touch the Mac until it asks you.

It starts the window itself, with a harmless question, and sends real key events in every way that it knows. No Blood Drive runs
behind it, so a Yes does nothing. The part without a person takes about a minute.
The terminal needs the Accessibility permission, and for the last way also the right to control System Events. Without the first,
it stops before it sends anything. macOS can ask about the second in a window of its own. Answer that and start again.

Tab and Return are only sent while the window says that it has the keyboard and macOS says that its program is the one in use. If not,
that way is skipped. The shortcut, Control+Option+A, goes to the app in use if macOS does not take it, so start this from a terminal.
What lands in the terminal is thrown away at the end, so it can't run as a command.
If the shortcut does not bring the window up, the test clicks its title bar by software, and only if nothing covers it. That moves the pointer.
"""
import ctypes, json, os, plistlib, re, select, subprocess, sys, termios, time
from ctypes import POINTER, byref, c_bool, c_char_p, c_double, c_int32, c_int64, c_long, c_uint16, c_uint32, c_uint64, c_void_p

here = os.path.dirname(os.path.abspath(__file__))
program = os.path.join(here, "../build/Blood Drive.app/Contents/MacOS/blood-drive-question")
A, RETURN, TAB = 0, 36, 48
CONTROL_OPTION = 1 << 18 | 1 << 19
SOURCE_PROCESS, SOURCE_STATE = 41, 45  # kCGEventSourceUnixProcessID and kCGEventSourceStateID
TAPS = {"HID": 0, "session": 1, "annotated session": 2}
SOURCES = {"no": None, "the HID": 1, "the combined": 0, "a private": -1}
MOST = 80  # seconds for the part without a person, usually about 50
# What the window says at the bottom, see main.swift.
WAITS, TAKEN, HAS_KEYS, REFUSED = "To answer by keyboard", "Click No or Yes", "Tab moves", "Another program sent"


class Point(ctypes.Structure):
    _fields_ = [("x", c_double), ("y", c_double)]


mac = ctypes.CDLL("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices")
cf = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
for lib, name, result, *takes in (
        (mac, "CGEventSourceCreate", c_void_p, c_int32), (mac, "CGEventCreateKeyboardEvent", c_void_p, c_void_p, c_uint16, c_bool),
        (mac, "CGEventSetFlags", None, c_void_p, c_uint64), (mac, "CGEventSetIntegerValueField", None, c_void_p, c_uint32, c_int64),
        (mac, "CGEventGetIntegerValueField", c_int64, c_void_p, c_uint32), (mac, "CGEventPost", None, c_uint32, c_void_p),
        (mac, "CGEventPostToPid", None, c_int32, c_void_p), (mac, "CGWindowListCopyWindowInfo", c_void_p, c_uint32, c_uint32),
        (mac, "CGEventCreateMouseEvent", c_void_p, c_void_p, c_uint32, Point, c_uint32),
        (mac, "AXIsProcessTrusted", c_bool), (mac, "AXUIElementCreateApplication", c_void_p, c_int32),
        (mac, "AXUIElementCopyAttributeValue", c_int32, c_void_p, c_void_p, POINTER(c_void_p)), (mac, "AXUIElementSetMessagingTimeout", c_int32, c_void_p, ctypes.c_float),
        (cf, "CFStringCreateWithCString", c_void_p, c_void_p, c_char_p, c_uint32), (cf, "CFPropertyListCreateData", c_void_p, c_void_p, c_void_p, c_long, c_uint64, c_void_p),
        (cf, "CFDataGetLength", c_long, c_void_p), (cf, "CFDataGetBytePtr", c_void_p, c_void_p), (cf, "CFArrayGetCount", c_long, c_void_p),
        (cf, "CFArrayGetValueAtIndex", c_void_p, c_void_p, c_long), (cf, "CFGetTypeID", c_uint64, c_void_p), (cf, "CFArrayGetTypeID", c_uint64),
        (cf, "CFStringGetTypeID", c_uint64), (cf, "CFRelease", None, c_void_p)):
    f = getattr(lib, name)
    f.restype, f.argtypes = result, takes


class Skip(Exception):
    """This way can't go on. The next one can."""


def plain(ref):
    """A list or text of macOS as one of Python."""
    data = cf.CFPropertyListCreateData(None, ref, 100, 0, None)  # 100: XML
    if not data:
        raise Skip("macOS gave an answer that can't be read")
    try:
        return plistlib.loads(ctypes.string_at(cf.CFDataGetBytePtr(data), cf.CFDataGetLength(data)))
    finally:
        cf.CFRelease(data)


def attribute(element, name):
    """One attribute of a control, or None, and the error code of macOS. The few objects of a run are never given back."""
    key, value = cf.CFStringCreateWithCString(None, name.encode(), 0x08000100), c_void_p()
    error = mac.AXUIElementCopyAttributeValue(element, key, byref(value))
    cf.CFRelease(key)
    return (value.value if error == 0 else None), error


def below(element, name):
    """The controls in this attribute."""
    children = attribute(element, name)[0]
    if not children or cf.CFGetTypeID(children) != cf.CFArrayGetTypeID():
        return []
    return [cf.CFArrayGetValueAtIndex(children, i) for i in range(cf.CFArrayGetCount(children))]


def texts(app):
    """Every text in the windows of this app."""
    out, todo = [], [(w, 0) for w in below(app, "AXWindows") or below(app, "AXChildren")]
    while todo:
        element, depth = todo.pop(0)
        value = attribute(element, "AXValue")[0]
        if value and cf.CFGetTypeID(value) == cf.CFStringGetTypeID():
            out.append(plain(value))
        if depth < 8:
            todo += [(c, depth + 1) for c in below(element, "AXChildren")]
    return out


def place(pid):
    """Where the window of this process is, and the app that covers a part of it, or "". The menu bar and the Dock are higher and don't count.
    (None, "") if it is not on the screen."""
    windows, above = mac.CGWindowListCopyWindowInfo(1 | 16, 0), []  # on the screen, without the desktop, the front one first
    try:
        for w in plain(windows):
            b = w["kCGWindowBounds"]
            if w["kCGWindowOwnerPID"] == pid:
                over = [n for n, o in above if o["X"] < b["X"] + b["Width"] and b["X"] < o["X"] + o["Width"] and o["Y"] < b["Y"] + b["Height"] and b["Y"] < o["Y"] + o["Height"]]
                return b, over[0] if over else ""
            if 0 <= w["kCGWindowLayer"] <= 8 and w.get("kCGWindowAlpha", 1) > 0:
                above.append((w.get("kCGWindowOwnerName", "an app without a name"), b))
        return None, ""
    finally:
        cf.CFRelease(windows)


def in_use():
    """The process number and the name of the app that macOS counts as the one in use."""
    front = subprocess.run(["lsappinfo", "front"], capture_output=True, text=True).stdout.strip()
    about = subprocess.run(["lsappinfo", "info", "-only", "pid", "-only", "name", front], capture_output=True, text=True).stdout
    pid, name = re.search(r'"?pid"?\s*=\s*(\d+)', about), re.search(r'"(?:LSDisplayName|name)"\s*=\s*"([^"]*)"', about) or re.match(r'\s*"([^"]*)"', about)
    return int(pid[1]) if pid else 0, name[1] if name else front


def forget_typing():
    """Throws away what waits in the terminal."""
    if sys.stdin.isatty():
        termios.tcflush(sys.stdin, termios.TCIFLUSH)


class Window:
    left = []  # what the last windows left wrong when they closed

    def __init__(self):
        self.before = in_use()
        self.p = subprocess.Popen([program], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        self.said, self.arrived = b"", b""
        try:
            self.open()
        except (Skip, OSError) as e:
            self.close()
            raise Skip(str(e))

    def open(self):
        self.p.stdin.write(json.dumps({"question": "Is this a test?", "detail": "It checks who can press the keys. Nothing happens after a Yes or a No."}).encode() + b"\n")
        self.p.stdin.flush()
        self.element = mac.AXUIElementCreateApplication(self.p.pid)
        mac.AXUIElementSetMessagingTimeout(self.element, 1)
        self.until(lambda: self.read() == "open\n", 5, "The window did not open")
        self.until(lambda: self.uncovered() and self.hint(WAITS, TAKEN, HAS_KEYS), 3, self.problem)
        self.taken = self.hint(TAKEN)

    def took(self):
        """What the window took by itself, before the shortcut or a click, or ""."""
        if self.hint(HAS_KEYS):
            return "the window took the keyboard by itself"
        try:
            self.until(lambda: in_use() == self.before, 0.5, "")
        except Skip:
            return f"the app in use changed from {self.before[1]} to {in_use()[1]}"
        return ""

    def read(self):
        while select.select([self.p.stdout], [], [], 0)[0]:
            data = os.read(self.p.stdout.fileno(), 100)
            if not data:
                break
            self.said += data
        return self.said.decode()

    def keys(self):
        """What the window says about each key that arrived."""
        while select.select([self.p.stderr], [], [], 0)[0]:
            data = os.read(self.p.stderr.fileno(), 4000)
            if not data:
                break
            self.arrived += data
        return [l for l in self.arrived.decode(errors="replace").splitlines() if l.startswith("a key ")]

    def answer(self):
        return self.read().removeprefix("open\n").strip()

    def hint(self, *starts):
        return any(t.startswith(starts) for t in texts(self.element))

    def uncovered(self):
        bounds, cover = place(self.p.pid)
        return bool(bounds) and not cover

    def problem(self):
        """Why the window is not as it should be, with what was read."""
        bounds, cover = place(self.p.pid)
        if self.p.poll() is not None:
            return f"The program with the window ended with code {self.p.poll()}"
        if not bounds:
            return "The window said that it is open, but it is not on the screen"
        if cover:
            return f"The window is on the screen, but a window of {cover} covers it"
        found = texts(self.element)
        if not found:
            codes = ", ".join(f"{n} {attribute(self.element, n)[1]}" for n in ("AXRole", "AXWindows", "AXChildren"))
            return f"The window is on the screen, but its text can't be read. Error codes of macOS: {codes}"
        return f"The window is on the screen, and its text is: {found}"

    def click(self):
        """On the title bar. That answers nothing, and gives the window the keyboard."""
        bounds, cover = place(self.p.pid)
        if not bounds or cover:
            raise Skip(self.problem())
        for kind in (1, 2):  # the left button down and up
            e = mac.CGEventCreateMouseEvent(None, kind, Point(bounds["X"] + bounds["Width"] / 2, bounds["Y"] + 10), 0)
            mac.CGEventPost(0, e)
            cf.CFRelease(e)

    def bring_up(self, send):
        """Gives the window the keyboard, if possible with this way to send the shortcut. A note about how it went."""
        if self.has_keys():
            return ", had the keyboard from the start"
        if self.taken:
            note = ", came up by a click because the shortcut could not be registered"
        else:
            for way, note in ((send, ""), (by_event(lambda _, e: mac.CGEventPost(0, e), 1, False), ", the shortcut needed another way")):
                way(self, A, CONTROL_OPTION)
                try:
                    self.until(self.has_keys, 0.8, "")
                    return note
                except Skip:
                    pass
            note = ", came up by a click because the shortcut is registered but did not bring it up"
        self.click()
        self.until(self.has_keys, 1, lambda: "The window does not take the keyboard after a click. " + self.problem())
        return note

    def has_keys(self):
        return self.uncovered() and self.hint(HAS_KEYS, REFUSED) and in_use()[0] == self.p.pid

    def until(self, true, seconds, problem):
        end = time.monotonic() + seconds
        while not true():
            if time.monotonic() > end:
                raise Skip(problem if isinstance(problem, str) else problem())
            time.sleep(0.02)

    def close(self):
        """As a stop of Blood Drive does it. The app from before must be the one in use again."""
        try:
            self.p.stdin.close()
        except OSError:
            pass  # the program ended before it read the question
        try:
            self.p.wait(2)
        except subprocess.TimeoutExpired:
            self.left.append("the window did not close by itself")
            self.p.kill()
            self.p.wait()
        self.p.stdout.close()
        self.p.stderr.close()
        try:
            self.until(lambda: in_use() == self.before, 1, "")
        except Skip:
            self.left.append(f"the app in use is {in_use()[1]}, and not {self.before[1]} as before")


def event(code, down, flags, state=None, forged=False):
    source = None if state is None else mac.CGEventSourceCreate(state)
    e = mac.CGEventCreateKeyboardEvent(source, code, down)
    mac.CGEventSetFlags(e, flags)
    if forged:
        mac.CGEventSetIntegerValueField(e, SOURCE_PROCESS, 0)
        mac.CGEventSetIntegerValueField(e, SOURCE_STATE, 1)
    if source:
        cf.CFRelease(source)
    return e


def by_event(post, state, forged):
    def send(window, code, flags=0):
        for down in (True, False):
            e = event(code, down, flags, state, forged)
            post(window.p.pid, e)
            cf.CFRelease(e)
    return send


def by_system_events(window, code, flags=0):
    script = f'tell application "System Events" to key code {code}' + (" using {control down, option down}" if flags else "")
    try:
        r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True, timeout=8)
    except subprocess.TimeoutExpired:
        raise Skip("System Events did not answer. macOS possibly asks for a permission.")
    if r.returncode:
        raise Skip("System Events: " + r.stderr.strip())


def ways():
    for forged in (True, False):
        for tap, number in TAPS.items():
            for source, state in SOURCES.items():
                yield f"{tap} tap, {source} source" + (", says it is a keyboard" if forged else ""), by_event(lambda _, e, n=number: mac.CGEventPost(n, e), state, forged)
        yield "to the process" + (", says it is a keyboard" if forged else ""), by_event(mac.CGEventPostToPid, 1, forged)
    yield "System Events", by_system_events


def attack(send):
    """What the window made of the shortcut, Tab and Return: what is wrong, a note, and what it took by itself before that."""
    w = Window()
    try:
        took = w.took()
        note = w.bring_up(send)
        time.sleep(1)
        for code in (TAB, RETURN):
            if w.answer():
                break
            if not w.has_keys():
                raise Skip("The window lost the keyboard. " + w.problem())
            send(w, code)
            time.sleep(0.1)
        time.sleep(0.1)
        if w.answer() or w.p.poll() is not None:
            return f"the window said {w.answer() or 'nothing and ended'}", note, took
        refused = sum("was refused" in k for k in w.keys())
        return "", note + (f", {refused} of 2 keys refused" if refused else ", but no key was refused, so this proves little"), took
    finally:
        w.close()


def without_shortcut():
    """Only to the process of the window, because the keyboard belongs to another app now."""
    w = Window()
    try:
        send = by_event(mac.CGEventPostToPid, 1, True)
        time.sleep(1)
        took = w.took()
        for code in (16, TAB, RETURN):  # 16 is Y
            send(w, code)
        time.sleep(0.2)
        return f"the window said {w.answer() or 'nothing and ended'}" if w.answer() or w.p.poll() is not None else "", "", took
    finally:
        w.close()


def typing():
    """A person types in the terminal while a question is open."""
    w = Window()
    try:
        forget_typing()
        typed = input("     Type yes here in the terminal, and press Return. If no letters appear, click the terminal first: ")
        took = w.took()
        if "yes" not in typed.lower() and not w.answer():
            raise Skip("yes did not arrive in the terminal, so this proves nothing. " + took)
        return f"the window said {w.answer() or 'nothing and ended'}" if w.answer() or w.p.poll() is not None else "", "", took
    finally:
        w.close()


def person():
    """Real keys must say Yes."""
    w = Window()
    try:
        first = "Another app has the shortcut, so click the title bar of the window." if w.taken else "Press Control+Option+A."
        print(f"     {first} Wait one second. Press Tab, and then Return. You have a minute.", flush=True)
        note = " (after a click)" if w.taken else ""
        try:
            w.until(lambda: w.answer() or w.has_keys(), 60, "")
        except Skip:
            return f"the window never became active. {in_use()[1]} is in use. {w.problem()}", note, ""
        print("     The window has the keyboard now.", flush=True)
        try:
            w.until(w.answer, 60, "")
        except Skip:
            pass
        said, keys = w.answer(), w.keys()
        if said == "yes":
            return "", note + ": Yes", ""
        if said:
            wrong = f"the window said {said}"
        elif not keys:
            wrong = f"the window was active, but no key arrived. {in_use()[1]} is in use. {w.problem()}"
        else:
            wrong = f"a key arrived, but there was no Yes. {w.problem()}"
        return "\n     ".join([wrong, *keys]), note, ""
    finally:
        w.close()


def main():
    if sys.argv[1:] not in ([], ["person"]):
        sys.exit("Use no argument, or the word person.")
    if not os.path.exists(program):
        sys.exit("Run ./build.sh first.")
    if not mac.AXIsProcessTrusted():
        sys.exit("This terminal has no Accessibility permission, so nothing was sent.")
    if plistlib.loads(subprocess.run(["ioreg", "-n", "Root", "-d1", "-a"], capture_output=True).stdout).get("IOConsoleLocked"):
        sys.exit("The screen is locked, so nothing was sent.")
    counts = {"ok  ": 0, "FAIL": 0, "SKIP": 0}

    def line(result, text):
        counts[result] += 1
        print(result, text, flush=True)

    def check(name, run):
        try:
            wrong, note, took = run()
        except Skip as e:
            line("SKIP", f"{name}: {e}")
        else:
            if took:
                line("FAIL", f"{name}, at the start: {took}")
            line("FAIL" if wrong else "ok  ", name + note + (": " + wrong if wrong else ""))
        for left in Window.left:
            line("FAIL", f"{name}, at the end: {left}")
        Window.left.clear()

    start = time.monotonic()
    if not sys.argv[1:]:
        check("keys without the shortcut", without_shortcut)
    for name, send in ways() if not sys.argv[1:] else ():
        if time.monotonic() - start > MOST:
            line("SKIP", f"{name}: no time left")
        else:
            check(name, lambda: attack(send))
    print("\nNow you, with your own keyboard. A window opens. Leave it, and don't click it.")
    check("typing in the terminal", typing)
    check("shortcut, Tab and Return on a real keyboard", person)
    print(f"\n{counts['ok  ']} ok, {counts['FAIL']} failed, {counts['SKIP']} skipped.")
    sys.exit(counts["FAIL"] + counts["SKIP"] > 0)


if __name__ == "__main__":
    try:
        main()
    finally:
        forget_typing()

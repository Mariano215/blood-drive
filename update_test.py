#!/usr/bin/env python3
"""Tests the update of the downloaded app with the real Sparkle, the real launcher and the real watcher, from a web server
on this Mac. The background app is the simulated one, and the voice app is a stand-in without a window or sound. Each test has
its own folder, identifier and update key, so it touches no real app, setting or keychain.
Run ./package.sh first, then ./update_test.py [TEST...]. The tests run at the same time, in about two minutes."""
import concurrent.futures, glob, http.server, json, os, plistlib, shutil, signal, socket, subprocess, sys, tempfile, threading, time, traceback

here = os.path.dirname(os.path.abspath(__file__))
REAL, VOICE = here + "/build/download/Blood Drive.app/Contents", "Helpers/Blood Drive Voice.app/Contents"
HOME = os.path.expanduser("~")
LSREGISTER = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
# Without a test folder, the simulated app would use the real one.
SERVE = """#include <mach-o/dyld.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
int main(int n, char **a) {
  char path[4096]; unsigned size = sizeof path;
  if (!getenv("BLOOD_DRIVE_DIR") || _NSGetExecutablePath(path, &size)) return 1;
  strcpy(strrchr(path, '/'), "/fake_app");
  a[0] = path; execv(path, a); return 1;
}"""


def run(*args, **more):
    p = subprocess.run(args, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=100, **more)
    assert p.returncode == 0, f"{args[0]}: {p.stdout}{p.stderr}"
    return p.stdout


def until(seconds, what, done):
    end = time.time() + seconds
    while not done():
        assert time.time() < end, "no " + what
        time.sleep(0.05)


def edit(path, **changes):
    all = plistlib.load(open(path, "rb"))
    plistlib.dump({**all, **changes}, open(path, "wb"))


class Mac:
    def __init__(self, name):
        self.t = os.path.realpath(tempfile.mkdtemp(prefix="bd", dir="/tmp"))
        self.id = "local.blood-drive-test." + name.replace("_", "-")
        self.app, self.d = self.t + "/Apps/Blood Drive.app", self.t + "/d"
        os.makedirs(self.t + "/Apps"), os.mkdir(self.d, 0o700)
        self.env = {**os.environ, "BLOOD_DRIVE_DIR": self.d}
        self.files, self.asked = {}, []
        mac = self

        class Web(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                mac.asked.append(self.path)
                data = mac.files.get(self.path)
                self.send_response(200 if data else 404)
                self.send_header("Content-Length", str(len(data or b"")))
                self.end_headers()
                self.wfile.write(data or b"")

            def log_message(self, *_):
                pass

        self.web = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Web)
        threading.Thread(target=self.web.serve_forever, daemon=True).start()
        self.releases = f"http://localhost:{self.web.server_port}/releases"
        self.key, self.public = KEYS[0]

    def make(self, app, version, voice="StandIn", serves=True, id=None):
        """A small app with the settings, the launcher and the Sparkle of the real one."""
        c, v = app + "/Contents", f"{app}/Contents/{VOICE}"
        for folder in (c + "/MacOS", v + "/MacOS"):
            os.makedirs(folder)
        shutil.copy(REAL + "/Info.plist", c), shutil.copy(f"{REAL}/{VOICE}/Info.plist", v)
        shutil.copy(REAL + "/MacOS/Blood Drive", c + "/MacOS")
        shutil.copytree(f"{REAL}/{VOICE}/Frameworks", v + "/Frameworks", symlinks=True)
        shutil.copy(here + "/build/fake_app", c + "/Helpers"), shutil.copy(here + "/build/test-client", c + "/Helpers/blood-drive")
        shutil.copy(tools + ("/serve" if serves else "/fails"), c + "/Helpers/blood_drive")
        shutil.copy(here + "/voice/.build/release/StandIn" if voice == "StandIn" else tools + "/fails", v + "/MacOS/BloodVoice")
        more = {"CFBundleVersion": version, "CFBundleShortVersionString": version, "NSAppTransportSecurity": {"NSAllowsArbitraryLoads": True},
                "LSEnvironment": {"BLOOD_DRIVE_DIR": self.d, "FAKE_LOG": self.t + "/fake", "FAKE_APPS": self.t}}
        edit(c + "/Info.plist", CFBundleIdentifier=id or self.id, SUFeedURL=self.releases + "/latest/download/appcast.xml", SUPublicEDKey=self.public, **more)
        edit(v + "/Info.plist", CFBundleIdentifier=self.id + ".voice", **more)
        # Sparkle's installer refuses an app of another team, so a signed build needs this: all parts of the copy have none.
        sparkle = f"{v}/Frameworks/Sparkle.framework"
        for part in glob.glob(sparkle + "/Versions/B/XPCServices/*.xpc") + [sparkle + "/Versions/B/Autoupdate", sparkle + "/Versions/B/Updater.app", sparkle]:
            run("codesign", "--force", "--sign", "-", part)
        for part in ("Helpers/fake_app", "Helpers/blood-drive", "Helpers/blood_drive", VOICE[:-9], ""):
            run("codesign", "--force", "--sign", "-", f"{c}/{part}" if part else app)
        return app

    def release(self, version, **how):
        """What package.sh makes of a new version, on the web server."""
        place = f"{self.t}/release/{version}"
        os.makedirs(place + "/voice")
        shutil.copy(here + "/package.sh", place), os.symlink(here + "/voice/.build", place + "/voice/.build")
        open(place + "/VERSION", "w").write(version + "\n"), open(place + "/key", "w").write(self.key)
        app = self.make(place + "/out/Blood Drive.app", version, **how)
        image = f"{place}/out/Blood-Drive-{version}.dmg"
        run("hdiutil", "create", "-quiet", "-srcfolder", app, "-volname", "Blood Drive", "-fs", "HFS+", "-format", "ULMO", image)
        run(place + "/package.sh", "appcast", "--not-notarized", "--key-file", place + "/key",
            env={**self.env, "BLOOD_DRIVE_PACKAGE": place + "/out", "BLOOD_DRIVE_RELEASES": self.releases})
        self.feed, self.download = "/releases/latest/download/appcast.xml", f"/releases/download/v{version}/Blood-Drive-{version}.dmg"
        self.files = {self.feed: open(place + "/out/appcast.xml", "rb").read(), self.download: open(image, "rb").read()}

    def sign_feed(self, text):
        file = self.t + "/feed.xml"
        open(file, "wb").write(text), open(self.t + "/feed.key", "w").write(self.key)
        run(SIGN, "--ed-key-file", self.t + "/feed.key", file)
        self.files[self.feed] = open(file, "rb").read()

    def open(self):
        run("/usr/bin/open", "-g", self.app)

    def start(self, version="1.0.0"):
        self.make(self.app, version)
        self.open()
        until(30, "start", lambda: f"{version} start" in self.log() and self.answers())

    def click(self, name="click"):
        open(f"{self.d}/{name}", "w").close()

    def log(self):
        return open(self.d + "/log.txt").read() if os.path.exists(self.d + "/log.txt") else ""

    def answers(self):
        return subprocess.run([here + "/build/test-client", "ping"], env=self.env, capture_output=True).returncode == 0

    def version(self):
        return plistlib.load(open(self.app + "/Contents/Info.plist", "rb"))["CFBundleVersion"]

    def pids(self):
        """What runs from the test folder, or from the folder where Sparkle keeps the parts for this identifier."""
        lines = subprocess.run(["ps", "-axww", "-o", "pid=,comm="], capture_output=True, text=True).stdout.splitlines()
        found = {int(l.split()[0]): l.split(None, 1)[1] for l in lines if self.t[8:] + "/" in l or f"/{self.id}/" in l}
        return {pid: "/private" + p if p.startswith("/tmp/") else p for pid, p in found.items()}

    def tree(self, root):
        return {os.path.relpath(os.path.join(folder, f), root): os.path.join(folder, f) for folder, dirs, files in os.walk(root) for f in files + dirs}

    def content(self, root):
        return {name: os.readlink(p) if os.path.islink(p) else open(p, "rb").read() if os.path.isfile(p) else "" for name, p in self.tree(root).items()}

    def is_good(self, version):
        """This version is whole, it runs, and nothing is left from the update."""
        assert self.version() == version, self.version()
        run("codesign", "--verify", "--strict", "--deep", self.app)
        until(20, "answer", self.answers)
        assert self.app + "/Contents/Helpers/fake_app" in self.pids().values(), self.pids()
        until(20, "end of the watcher", lambda: not any("/Previous version/" in p for p in self.pids().values()))
        assert not os.path.exists(self.d + "/Previous version") and os.listdir(self.t + "/Apps") == ["Blood Drive.app"], os.listdir(self.t + "/Apps")

    def power_off(self):
        """Everything ends, also Sparkle's installer, and also what starts at just this moment."""
        quiet = time.time() + 1
        while time.time() < quiet:
            for pid in self.pids():
                quiet = time.time() + 1
                try:
                    os.kill(pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            time.sleep(0.05)

    def end(self):
        self.power_off()
        self.web.shutdown()
        for app in glob.glob(self.t + "/**/Blood Drive*.app", recursive=True):
            subprocess.run([LSREGISTER, "-u", app], capture_output=True)
        # Only the names of this test.
        for id in (self.id, self.id + ".voice"):
            subprocess.run(["defaults", "delete", id], capture_output=True)
            for place in (f"Caches/{id}", f"HTTPStorages/{id}", f"Preferences/{id}.plist"):
                path = f"{HOME}/Library/{place}"
                shutil.rmtree(path) if os.path.isdir(path) else os.path.exists(path) and os.remove(path)
        shutil.rmtree(self.t)


def refused(m, reason, asked_for_download=True):
    """After the click, the app says no, and nothing changed."""
    before = m.content(m.app)
    m.click()
    until(60, "answer to the click", lambda: "1.0.0 dismissed" in m.log() and ("error" in m.log() or "none" in m.log()))
    assert reason in m.log(), m.log()
    assert (m.download in m.asked) == asked_for_download, m.asked
    time.sleep(2)
    assert m.content(m.app) == before and "installing" not in m.log(), m.log()
    m.is_good("1.0.0")


def test_a_good_update(m):
    m.release("2.0.0")
    m.start()
    time.sleep(2)
    assert m.asked == [] and m.version() == "1.0.0", "It did something before the click."
    m.click()
    until(60, "new version", lambda: "2.0.0 start" in m.log())
    m.is_good("2.0.0")
    assert "tell" not in m.log() and "question" not in m.log() and "note" not in m.log(), m.log()
    assert m.log().count("2.0.0 start") == 1, m.log()
    # And the next one.
    m.release("2.1.0")
    m.click()
    until(60, "third version", lambda: "2.1.0 start" in m.log())
    m.is_good("2.1.0")


def quit_and_open(m):
    """Quit Blood Drive ends all of it, nothing starts by itself, and the command starts only the background part."""
    m.click("quit")
    until(20, "end", lambda: not m.pids())
    time.sleep(3)
    assert not m.pids() and "not quit" not in m.log(), (m.pids(), m.log())
    run(m.app + "/Contents/Helpers/blood-drive", "1", "press", "a", env=m.env)
    time.sleep(2)
    assert m.log().count("1.0.0 start") == 1 and not any(VOICE in p for p in m.pids().values()), (m.pids(), m.log())
    m.open()
    until(30, "start", lambda: m.log().count("1.0.0 start") == 2 and m.answers())


def test_a_good_update_after_quit(m):
    m.release("2.0.0")
    m.start()
    quit_and_open(m)
    m.click()
    until(60, "new version", lambda: "2.0.0 start" in m.log())
    m.is_good("2.0.0")


def test_a_bad_update_after_quit(m):
    m.release("2.0.0", voice="fails")
    m.start()
    quit_and_open(m)
    m.click()
    until(60, "replacement", lambda: m.version() == "2.0.0")
    until(130, "old version again", lambda: m.log().count("1.0.0 start") == 3)
    m.is_good("1.0.0")


def test_a_wrong_key(m):
    m.key, m.public = KEYS[1]
    m.release("2.0.0")
    m.key, m.public = KEYS[0]
    m.start()
    refused(m, "EdDSA signature does not match. Data of the appcast", False)


def test_a_download_with_a_wrong_key(m):
    m.release("2.0.0")
    image = m.t + "/image.dmg"
    open(image, "wb").write(m.files[m.download]), open(m.t + "/other.key", "w").write(KEYS[1][0])
    old = m.files[m.feed].decode().split('edSignature="')[1].split('"')[0]
    m.sign_feed(m.files[m.feed].replace(old.encode(), run(SIGN, "--ed-key-file", m.t + "/other.key", "-p", image).strip().encode()))
    m.start()
    refused(m, "EdDSA signature does not match. Data of the update")


def test_a_changed_download(m):
    m.release("2.0.0")
    data = bytearray(m.files[m.download])
    data[len(data) // 2] ^= 1
    m.files[m.download] = bytes(data)
    m.start()
    refused(m, "EdDSA signature does not match. Data of the update")


def test_a_changed_list(m):
    m.release("2.0.0")
    m.files[m.feed] = m.files[m.feed].replace(b"<title>Blood Drive 2", b"<title>Blood Drove 2")
    m.start()
    refused(m, "EdDSA signature does not match. Data of the appcast", False)


def test_a_list_without_a_signature(m):
    m.release("2.0.0")
    m.files[m.feed] = m.files[m.feed].split(b"<!-- sparkle-signatures")[0]
    assert b"</rss>" in m.files[m.feed]
    m.start()
    refused(m, "there is no EdDSA signature in the appcast", False)


def test_a_release_of_another_app(m):
    # package.sh takes the name in the list from the app. Sparkle does not compare the name in the app itself.
    m.release("2.0.0", id="local.other")
    m.start()
    refused(m, "no sparkle:bundleIdentifier element in the feed matches", False)


def test_an_older_version(m):
    m.release("0.9.0")
    m.start()
    refused(m, "none", False)


def test_a_new_version_whose_voice_app_does_not_start(m):
    m.release("2.0.0", voice="fails")
    m.start()
    m.click()
    until(60, "replacement", lambda: m.version() == "2.0.0")
    until(130, "old version again", lambda: m.log().count("1.0.0 start") == 2)
    assert "Version 2.0.0 of Blood Drive did not start, so version 1.0.0 is back." in m.log(), m.log()
    m.is_good("1.0.0")


def test_a_new_version_whose_background_app_does_not_start(m):
    m.release("2.0.0", serves=False)
    m.start()
    m.click()
    until(60, "new version", lambda: "2.0.0 start" in m.log())
    until(130, "old version again", lambda: m.log().count("1.0.0 start") == 2)
    m.is_good("1.0.0")


def test_the_power_goes_off_before_the_change(m):
    m.release("2.0.0")
    m.start()
    m.click()
    until(60, "copy", lambda: os.path.exists(m.d + "/Previous version/trial.json"))
    m.power_off()
    # Sparkle may have been faster. Both versions are right, but the app must be whole.
    m.open()
    until(60, "start", m.answers)
    m.is_good(m.version())


def test_the_power_goes_off_after_the_change(m):
    m.release("2.0.0")
    m.start()
    m.click()
    until(60, "replacement", lambda: m.version() == "2.0.0")
    m.power_off()
    m.open()
    until(60, "start", lambda: "2.0.0 start" in m.log())
    m.is_good("2.0.0")


def test_the_power_goes_off_after_a_bad_change(m):
    m.release("2.0.0", voice="fails")
    m.start()
    m.click()
    until(60, "replacement", lambda: m.version() == "2.0.0")
    m.power_off()
    m.open()
    until(130, "old version again", lambda: m.log().count("1.0.0 start") == 2)
    m.is_good("1.0.0")


def test_an_old_background_app_does_not_answer_for_the_new_one(m):
    # A command in a terminal started it again just before the change.
    old = subprocess.Popen([here + "/build/fake_app"], env={**m.env, "FAKE_LOG": m.t + "/fake", "FAKE_APPS": m.t}, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    until(20, "old app", m.answers)
    os.mkdir(m.d + "/Previous version", 0o700)
    m.make(m.d + "/Previous version/Blood Drive.app", "1.0.0")
    # The watcher compares whole times, and the clock of the files is not finer than this.
    time.sleep(1)
    m.make(m.app, "2.0.0")
    json.dump({"app": m.app.removeprefix("/private"), "from": "1.0.0", "to": "2.0.0"}, open(m.d + "/Previous version/trial.json", "w"))
    m.open()
    until(20, "end of the old app", lambda: old.poll() is not None)
    until(60, "new version", lambda: m.version() == "2.0.0" and not os.path.exists(m.d + "/Previous version"))
    m.is_good("2.0.0")


def test_the_move_from_install_sh(m):
    old, home = m.t + "/old", m.t + "/home"
    for folder in (old + "/Blood Drive.app/Contents/MacOS", old + "/Previous version", home + "/.local/bin", home + "/Library/LaunchAgents"):
        os.makedirs(folder)
    shutil.copy(here + "/build/fake_app", old + "/Blood Drive.app/Contents/MacOS/blood_drive"), shutil.copy(here + "/build/test-client", old + "/blood-drive")
    os.symlink(old + "/blood-drive", home + "/.local/bin/blood-drive")
    agent = home + "/Library/LaunchAgents/local.blood-drive.start.plist"
    plistlib.dump({"Label": "local.blood-drive.start", "RunAtLoad": True, "ProgramArguments": ["/usr/bin/open", "-g", old + "/Blood Drive.app"]}, open(agent, "wb"))
    open(old + "/my notes.txt", "w").write("mine"), open(m.d + "/settings.json", "w").write("{}")
    # The old one runs, so the new background app ends at once, but the voice app opens.
    before = subprocess.Popen([old + "/Blood Drive.app/Contents/MacOS/blood_drive"], env={**m.env, "FAKE_LOG": m.t + "/fake", "FAKE_APPS": m.t}, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    until(20, "old app", m.answers)
    m.make(m.app, "1.0.0")
    m.open()
    until(30, "start", lambda: "1.0.0 start" in m.log())
    assert before.poll() is None
    m.click("move")
    until(30, "move", lambda: "moved" in m.log())
    assert "1.0.0 moved" in m.log(), m.log()
    before.wait(5)
    assert os.listdir(old) == ["my notes.txt"] and open(m.d + "/settings.json").read() == "{}", os.listdir(old)
    assert os.path.realpath(home + "/.local/bin/blood-drive") == m.app + "/Contents/Helpers/blood-drive"
    job = plistlib.load(open(agent, "rb"))
    job["ProgramArguments"][2] = os.path.realpath(job["ProgramArguments"][2])
    assert job == {"Label": "local.blood-drive.start", "RunAtLoad": True, "ProgramArguments": ["/usr/bin/open", "-g", m.app, "--args", "serve"]}, job
    # The command finds the app around it and starts it.
    run(home + "/.local/bin/blood-drive", "1", env=m.env)
    m.is_good("1.0.0")


def test_the_permission_comes_later(m):
    fake = m.t + "/fake"
    count = lambda name: len(open(f"{fake}.{name}").readlines()) if os.path.exists(f"{fake}.{name}") else 0
    open(fake + ".forbidden", "w").close()
    m.start()
    pids = lambda name: {pid for pid, p in m.pids().items() if p.endswith(name)}
    launcher, first, voice = pids("/MacOS/Blood Drive"), pids("/fake_app"), pids("/BloodVoice")
    assert len(launcher) == len(first) == len(voice) == 1, m.pids()
    until(20, "no", lambda: "1.0.0 not allowed" in m.log())
    until(20, "second check", lambda: count("checks") > 2)
    assert pids("/fake_app") == first
    # A program is in the middle of a task.
    task = socket.socket(socket.AF_UNIX)
    task.connect(m.d + "/control.sock")
    task.sendall(b'{"id":1,"op":"task"}\n')
    os.remove(fake + ".forbidden")
    until(20, "yes", lambda: "1.0.0 allowed" in m.log())
    time.sleep(3)
    assert pids("/fake_app") == first, "It ended a task."
    task.close()
    until(20, "new background app", lambda: pids("/fake_app") and pids("/fake_app") != first and m.answers())
    second, checks = pids("/fake_app"), count("checks")
    time.sleep(8)
    assert pids("/fake_app") == second and len(second) == 1 and count("checks") == checks, "It still looks."
    assert pids("/MacOS/Blood Drive") == launcher and pids("/BloodVoice") == voice
    # The quit of a person is no restart.
    run(here + "/build/test-client", "quit", env=m.env)
    until(10, "end", lambda: not pids("/MacOS/Blood Drive") and not pids("/fake_app"))


def new_key():
    lines = run("swift", "-e", "import CryptoKit; let k = Curve25519.Signing.PrivateKey(); print(k.rawRepresentation.base64EncodedString()); print(k.publicKey.rawRepresentation.base64EncodedString())").split()
    return lines[0], lines[1]


def one(name, test):
    m = Mac(name[5:])
    try:
        test(m)
        return None
    except Exception as e:
        line = traceback.extract_tb(e.__traceback__)[1].lineno
        return f"line {line}: {type(e).__name__} {e}\n{m.log()}"
    finally:
        m.end()


if __name__ == "__main__":
    assert os.path.exists(REAL), "Run ./package.sh first."
    SIGN = here + "/voice/.build/artifacts/sparkle/Sparkle/bin/sign_update"
    run("swift", "build", "-c", "release", "--build-system", "native", "--product", "StandIn", cwd=here + "/voice", env={**os.environ, "BLOOD_DRIVE_STAND_IN": "1"})
    for entry, out in (("fake_app.main", "fake_app"), ("client.main", "test-client")):
        run(HOME + "/.blood/bin/blood", "build", entry, "-o", "build/" + out, cwd=here)
    tools = tempfile.mkdtemp()
    for name, code in (("serve", SERVE), ("fails", "int main(void) { return 1; }")):
        subprocess.run(["cc", "-x", "c", "-", "-o", f"{tools}/{name}"], input=code.encode(), check=True)
    KEYS = [new_key(), new_key()]
    tests = {n: t for n, t in globals().items() if n.startswith("test_") and (not sys.argv[1:] or n in sys.argv[1:])}
    failed = 0
    with concurrent.futures.ThreadPoolExecutor(5) as pool:
        # The slow ones first.
        jobs = {pool.submit(one, n, t): n for n, t in sorted(tests.items(), key=lambda item: "start" not in item[0] and "bad" not in item[0])}
        for job in concurrent.futures.as_completed(jobs):
            problem = job.result()
            failed += problem is not None
            print("ok  " if problem is None else "FAIL", jobs[job] + (": " + problem if problem else ""), flush=True)
    shutil.rmtree(tools)
    sys.exit(failed > 0)

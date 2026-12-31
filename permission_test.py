#!/usr/bin/env python3
"""Makes two copies of the downloaded app, an older and a newer version, for the test with a person: does one permission
cover the background app inside, and does it stay after an update? The copies have a name, an identifier and a folder of
their own, so the installed Blood Drive is not touched. The steps are in docs/permission-test.md. Run ./package.sh first.

  build        makes both copies, signs them with SIGN_IDENTITY, and makes the update list with a throwaway key
  rehearse     does the update with the same signature and a silent voice app, in a temporary folder
  install      puts the older one in /Applications
  renew        puts the older one of a new build in its place, and keeps its settings
  serve        is the web server with the update, on this Mac only
  open         opens the app, or restarts it after the permission was given
  sum          6 times 7 in Calculator, through the background app
  state        shows what runs
  clean        ends the test app and removes its files"""
import ctypes, functools, http.server, os, plistlib, shutil, signal, subprocess, sys, tempfile, time

here = os.path.dirname(os.path.abspath(__file__))
SOURCE, WORK = here + "/build/download/Blood Drive.app", here + "/build/permission-test"
NAME, ID = "Blood Drive Test.app", "io.github.mariano215.blood-drive.test"
OLD, NEW, PORT = "0.9.2", "0.9.3", int(os.environ.get("PORT", 48613))
APP, HOME = "/Applications/" + NAME, os.path.expanduser("~")
DIR = HOME + "/Library/Application Support/Blood Drive Test"
VOICE = "Contents/Helpers/Blood Drive Voice.app"
SIGN = here + "/voice/.build/artifacts/sparkle/Sparkle/bin/sign_update"
IDENTITY = os.environ.get("SIGN_IDENTITY", "-")


def run(*args, check=True, **more):
    p = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, stdin=subprocess.DEVNULL, timeout=100, **more)
    if check and p.returncode:
        sys.exit(f"{args[0]} failed: {p.stdout}")
    return p.stdout


def edit(path, **changes):
    all = plistlib.load(open(path, "rb"))
    plistlib.dump({**all, **changes}, open(path, "wb"))


def seal(path, *more):
    # No time stamp, because that would ask Apple's server.
    run("codesign", "--force", "--options", "runtime", "--timestamp=none", "--sign", IDENTITY, *more, path)


def make(app, version, id, folder, key, silent=False):
    shutil.rmtree(app, ignore_errors=True)
    run("ditto", SOURCE, app)
    voice = f"{app}/{VOICE}"
    if silent:
        shutil.copy(here + "/voice/.build/release/StandIn", voice + "/Contents/MacOS/BloodVoice")
    more = {"CFBundleShortVersionString": version, "CFBundleVersion": version, "LSEnvironment": {"BLOOD_DRIVE_DIR": folder},
            "NSAppTransportSecurity": {"NSExceptionDomains": {"localhost": {"NSExceptionAllowsInsecureHTTPLoads": True}}}}
    edit(app + "/Contents/Info.plist", CFBundleIdentifier=id, CFBundleName="Blood Drive Test", CFBundleDisplayName="Blood Drive Test",
         SUFeedURL=f"http://localhost:{PORT}/{id}/appcast.xml", SUPublicEDKey=key, **more)
    edit(voice + "/Contents/Info.plist", CFBundleIdentifier=id + ".voice", CFBundleName="Blood Drive Test", CFBundleDisplayName="Blood Drive Test", **more)
    programs = {f"{app}/Contents/MacOS/Blood Drive": id, voice + "/Contents/MacOS/BloodVoice": id + ".voice", voice + "/Contents/MacOS/Fang": id + ".voice.fang",
                f"{app}/Contents/Helpers/blood_drive": id + ".background", f"{app}/Contents/Helpers/blood-drive": id + ".command", f"{app}/Contents/Helpers/blood-drive-claude": id + ".claude", f"{app}/Contents/Helpers/blood-drive-question": id + ".question", f"{app}/Contents/Helpers/blood-drive-mac": id + ".mac"}
    for file in programs:
        # Both versions come from the same code. This makes the programs differ, as in a real update.
        run("install_name_tool", "-add_rpath", "/version/" + version, file)
    rights = tempfile.NamedTemporaryFile(suffix=".plist")
    plistlib.dump({"com.apple.security.device.audio-input": True, **({"com.apple.security.cs.disable-library-validation": True} if IDENTITY == "-" else {})}, rights)
    rights.flush()
    sparkle = voice + "/Contents/Frameworks/Sparkle.framework"
    for part in (sparkle + "/Versions/B/Autoupdate", sparkle + "/Versions/B/Updater.app", sparkle, voice + "/Contents/Frameworks/libswiftCompatibilitySpan.dylib"):
        seal(part)
    seal(voice + "/Contents/MacOS/Fang", "--identifier", id + ".voice.fang")
    seal(voice, "--entitlements", rights.name)
    for file, name in list(programs.items())[3:]:
        seal(file, "--identifier", name)
    # As in package.sh.
    seal(app, "--entitlements", rights.name)
    run("codesign", "--verify", "--strict", "--deep", app)


def requirement(path):
    return run("codesign", "-d", "-r-", path).split("designated => ")[1].strip()


def build(id=ID, folder=DIR, work=WORK, silent=False):
    os.makedirs(work, exist_ok=True)
    keys = run("swift", "-e", "import CryptoKit; let k = Curve25519.Signing.PrivateKey(); print(k.rawRepresentation.base64EncodedString()); print(k.publicKey.rawRepresentation.base64EncodedString())").split()
    old, new, web = f"{work}/old/{NAME}", f"{work}/new/{NAME}", f"{work}/web/{id}"
    os.makedirs(web, exist_ok=True)
    for app, version in ((old, OLD), (new, NEW)):
        make(app, version, id, folder, keys[1], silent)
    for part in ("", "/Contents/Helpers/blood_drive", "/" + VOICE):
        # An ad hoc signature fits only its own file.
        for a, b in ((old, new), (new, old)) if IDENTITY != "-" else ():
            run("codesign", "--verify", "-R=" + requirement(a + part), b + part)
        hashes = [next(l for l in run("codesign", "-dvvv", app + part).splitlines() if l.startswith("CDHash=")) for app in (old, new)]
        assert hashes[0] != hashes[1], part
    if IDENTITY != "-":
        print("Each version meets the requirement of the other, and their code differs. It is:", requirement(old), sep="\n  ")
    image = f"{web}/update.dmg"
    if os.path.exists(image):
        os.remove(image)
    run("hdiutil", "create", "-quiet", "-srcfolder", new, "-volname", "Blood Drive Test", "-fs", "HFS+", "-format", "ULMO", image)
    with tempfile.NamedTemporaryFile("w", suffix=".key") as key:
        key.write(keys[0] + "\n"), key.flush()
        signature = run(SIGN, "--ed-key-file", key.name, "-p", image).strip()
        with open(web + "/appcast.xml", "w") as f:
            f.write(f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
<channel>
<title>Blood Drive Test</title>
<sparkle:bundleIdentifier>{id}</sparkle:bundleIdentifier>
<item>
<title>Blood Drive Test {NEW}</title>
<sparkle:version>{NEW}</sparkle:version>
<sparkle:shortVersionString>{NEW}</sparkle:shortVersionString>
<sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion>
<enclosure url="http://localhost:{PORT}/{id}/update.dmg" length="{os.path.getsize(image)}" type="application/octet-stream" sparkle:edSignature="{signature}"/>
</item>
</channel>
</rss>
""")
        run(SIGN, "--ed-key-file", key.name, web + "/appcast.xml")
        run(SIGN, "--ed-key-file", key.name, "--verify", web + "/appcast.xml")
    print("The update list is signed.")


def web(work):
    handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=work + "/web")
    return http.server.ThreadingHTTPServer(("127.0.0.1", PORT), handler)


def pids(app):
    lines = run("ps", "-axww", "-o", "pid=,comm=").splitlines()
    return {int(l.split()[0]): l.split(None, 1)[1] for l in lines if app.removeprefix("/private") + "/" in l}


def show(app):
    """What runs, and which app macOS holds responsible for it. That app needs the permission."""
    lib = ctypes.CDLL(None)
    for pid, program in pids(app).items():
        owner = lib.responsibility_get_pid_responsible_for_pid(pid)
        print(f"  {pid} {program.replace(app + '/', '')}, responsible: {owner} {run('ps', '-p', str(owner), '-o', 'comm=', check=False).strip()}")


def until(seconds, what, done):
    end = time.time() + seconds
    while not done():
        if time.time() > end:
            sys.exit("No " + what + ".")
        time.sleep(0.1)


def command(app, folder, *words):
    p = subprocess.run([app + "/Contents/Helpers/blood-drive", *words], env={**os.environ, "BLOOD_DRIVE_DIR": folder}, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=100)
    return p.returncode, p.stdout + p.stderr


def rehearse():
    """The same signature, with a silent voice app and another identifier."""
    t = os.path.realpath(tempfile.mkdtemp(prefix="bdp", dir="/tmp"))
    id, app, folder = ID + ".rehearsal", f"{t}/Apps/{NAME}", t + "/d"
    try:
        os.mkdir(folder, 0o700)
        build(id, folder, t + "/work", silent=True)
        server = web(t + "/work")
        import threading
        threading.Thread(target=server.serve_forever, daemon=True).start()
        run("ditto", f"{t}/work/old/{NAME}", app)
        log = lambda: open(folder + "/log.txt").read() if os.path.exists(folder + "/log.txt") else ""
        run("open", "-g", app)
        until(30, "start", lambda: OLD + " start" in log() and command(app, folder, "ping")[0] == 0)
        show(app)
        open(folder + "/click", "w").close()
        until(60, "new version: " + log(), lambda: NEW + " start" in log())
        until(30, "answer", lambda: command(app, folder, "ping")[0] == 0 and not os.path.exists(folder + "/Previous version"))
        show(app)
        print(log())
    finally:
        for pid in pids(t[8:]):
            os.kill(pid, signal.SIGKILL)
        time.sleep(0.5)
        forget(id)
        shutil.rmtree(t)


def forget(id):
    for name in (id, id + ".voice"):
        run("defaults", "delete", name, check=False)
        for place in ("Caches", "HTTPStorages"):
            shutil.rmtree(f"{HOME}/Library/{place}/{name}", ignore_errors=True)


def install():
    if os.path.exists(APP) or os.path.exists(DIR):
        sys.exit("There is a test app already. Run clean first.")
    put()


def renew():
    remove()
    put()


def put():
    run("ditto", f"{WORK}/old/{NAME}", APP)
    # The app then knows about the newer version, and does not ask GitHub today.
    run("defaults", "write", ID + ".voice", "newestVersion", NEW)
    run("defaults", "write", ID + ".voice", "updateAnswerAt", "-date", time.strftime("%Y-%m-%d %H:%M:%S +0000", time.gmtime()))
    print("Installed", APP)


def open_app():
    if pids(APP) and command(APP, DIR, "ping")[0] == 0:
        command(APP, DIR, "quit")
        until(10, "end of the background app", lambda: not any(p.endswith(("/blood_drive", "/Blood Drive")) for p in pids(APP).values()))
    run("open", APP)
    until(30, "answer from the background app", lambda: command(APP, DIR, "ping")[0] == 0)
    state()


def state():
    print("Version", plistlib.load(open(APP + "/Contents/Info.plist", "rb"))["CFBundleVersion"], "is installed.")
    print("Signature:", run("codesign", "--verify", "--strict", "--deep", APP, check=False) or "good")
    print("Copy of the old version:", "there" if os.path.exists(DIR + "/Previous version") else "none")
    show(APP)


def sum():
    code, out = command(APP, DIR, "open", "Calculator")
    print(out.strip())
    if code:
        sys.exit(code)
    pid = out.split("process ID ")[1].split()[0]
    listed = command(APP, DIR, pid)[1]
    for key in ("Clear", "All Clear"):
        if any(l.endswith("AXButton " + key) for l in listed.splitlines()):
            command(APP, DIR, pid, "press", key)
            listed = command(APP, DIR, pid)[1]
    code, out = command(APP, DIR, pid, "press", "6", "Multiply", "7", "Equals")
    print(out.strip())
    time.sleep(1)
    print("Calculator shows:", [l.split("value:")[1] for l in command(APP, DIR, pid)[1].splitlines() if "value:" in l])
    sys.exit(code)


def remove():
    if os.path.exists(APP):
        assert plistlib.load(open(APP + "/Contents/Info.plist", "rb"))["CFBundleIdentifier"] == ID
        for pid in pids(APP):
            os.kill(pid, signal.SIGTERM)
        until(15, "end of the test app", lambda: not pids(APP))
        shutil.rmtree(APP)


def clean():
    remove()
    shutil.rmtree(DIR, ignore_errors=True)
    forget(ID)
    print("Removed. The entries in System Settings stay until a person removes them.")


if __name__ == "__main__":
    steps = {"build": build, "rehearse": rehearse, "install": install, "renew": renew, "serve": lambda: web(WORK).serve_forever(), "open": open_app, "sum": sum, "state": state, "clean": clean}
    if len(sys.argv) != 2 or sys.argv[1] not in steps:
        sys.exit(__doc__)
    steps[sys.argv[1]]()

#!/usr/bin/env python3
"""Tests install.sh with stand-ins for Blood, Swift, Ollama, open, launchctl and the downloads, a temporary HOME
and a temporary target. It uses the simulated background app, so it touches no real app, setting or permission.
Run ./install_test.py [TEST...]. It needs build/fake_app and build/test-client, which control_test.py builds."""
import os, plistlib, pty, re, select, shutil, signal, subprocess, sys, tempfile, time

here = os.path.dirname(os.path.abspath(__file__))
APP, VOICE, OLD, NEW = "Blood Drive.app", "Blood Drive Voice.app", "Previous version", "New version"
START, END = "# >>> Blood Drive >>>", "# <<< Blood Drive <<<"
BROKEN = 'alias blood-drive="/Applications/Blood Drive/blood-drive"'
RIGHT = "alias blood-drive='\"/Applications/Blood Drive/blood-drive\"'"

STANDINS = {
    "sw_vers": 'cat "$T/mac"', "sysctl": 'cat "$T/arm"',
    "xcode-select": '[ ! -e "$T/no-tools" ] && echo "$T/tools"',
    "xcodebuild": '[ ! -e "$T/no-xcode" ]',
    "ollama": 'echo "ollama $*" >> "$T/log"; [ ! -e "$T/no-ollama" ] || exit 1; [ "$1" != list ] || { echo "NAME ID"; cat "$T/models"; }',
    "launchctl": 'echo "launchctl $*" >> "$T/log"',
    # The downloaded installer makes Blood in HOME.
    "curl": 'echo "curl $*" >> "$T/log"; [ ! -e "$T/no-net" ] || exit 1; echo \'echo "installer $*" >> "$T/log"; "$T/bin/make-blood"\' > "$4"',
    "make-blood": 'mkdir -p "$HOME/.blood/bin" "$HOME/.blood/toolchains/v0.0.26"; cp "$T/bin/blood" "$HOME/.blood/bin/blood"; cp "$T/bin/blood" "$HOME/.blood/toolchains/v0.0.26/blood"',
    # blood build ENTRY -o FILE
    "blood": 'echo "blood $2" >> "$T/log"; [ ! -e "$T/no-build" ] || { echo "error: this is refused"; exit 1; }; rm -f "$4"\n'
             'case "$2" in client.main) cp "$T/client" "$4" ;; *) if [ -e "$T/no-start" ]; then cp /usr/bin/false "$4"; else cp "$T/server" "$4"; fi ;; esac',
    "swiftc": 'for out in "$@"; do :; done; cp /usr/bin/true "$out"',
    "swift": 'echo "swift $*" >> "$T/log"; [ ! -e "$T/no-voice-build" ] || exit 1; mkdir -p .build/release .build/checkouts; cp "$T/sleeper" .build/release/BloodVoice; cp "$T/sleeper" .build/release/Fang\n'
             'f=.build/release/Sparkle.framework; b=$f/Versions/B; mkdir -p $b/Resources $b/Updater.app/Contents/MacOS; ln -sfn B $f/Versions/Current; ln -sfn Versions/Current/Sparkle $f/Sparkle; ln -sfn Versions/Current/Resources $f/Resources\n'
             'for p in Sparkle Autoupdate Updater.app/Contents/MacOS/Updater; do cp "$T/sleeper" $b/$p; done\n'
             'plutil -create xml1 $b/Resources/Info.plist; plutil -insert CFBundleExecutable -string Sparkle $b/Resources/Info.plist; plutil -insert CFBundleIdentifier -string local.blood-drive-test.sparkle $b/Resources/Info.plist\n'
             'plutil -create xml1 $b/Updater.app/Contents/Info.plist; plutil -insert CFBundleExecutable -string Updater $b/Updater.app/Contents/Info.plist; plutil -insert CFBundleIdentifier -string local.blood-drive-test.updater $b/Updater.app/Contents/Info.plist',
    # The real one starts an app outside the terminal's session.
    "open": 'trap "" HUP; echo "open $*" >> "$T/log"; [ "$1" != -g ] || shift\n'
            'case "$1" in *Voice.app) "$1/Contents/MacOS/BloodVoice" > /dev/null 2>&1 & ;; *.app) "$1/Contents/MacOS/blood_drive" > /dev/null 2>&1 & ;; esac',
}


class Mac:
    """A Mac with everything there, in a folder with spaces."""

    def __init__(self):
        self.t = os.path.realpath(tempfile.mkdtemp(prefix="bd", dir="/tmp"))
        self.home, self.repo, self.target, self.bin = self.t + "/my home", self.t + "/the code", self.t + "/Apps/Blood Drive", self.t + "/bin"
        self.rc, self.agent = self.home + "/.zshrc", self.home + "/Library/LaunchAgents/local.blood-drive.start.plist"
        for d in (self.home + "/Library/Application Support/Blood Drive", self.repo + "/voice/Sources/Fang", self.t + "/Apps", self.bin, self.t + "/tools"):
            os.makedirs(d)
        os.chmod(self.home + "/Library/Application Support/Blood Drive", 0o700)
        self.settings = self.home + "/Library/Application Support/Blood Drive/settings.json"
        self.write(self.settings, "{}")
        for f in ("install.sh", "build.sh", "workspace.blood", "VERSION", "voice/app.sh", "design/brand/AppIcon.icns"):
            os.makedirs(os.path.dirname(f"{self.repo}/{f}"), exist_ok=True)
            shutil.copy(f"{here}/{f}", f"{self.repo}/{f}")
        # The tests don't depend on the real version.
        self.write(self.repo + "/VERSION", "0.1.0\n")
        shutil.copytree(here + "/voice/Sources/Fang/Art", self.repo + "/voice/Sources/Fang/Art")
        # The apps of a test have identifiers of their own.
        for f in ("build.sh", "voice/app.sh"):
            text = open(f"{self.repo}/{f}").read()
            self.write(f"{self.repo}/{f}", text.replace("local.blood-drive", "local.blood-drive-test"))
        shutil.copy(here + "/build/fake_app", self.t + "/server")
        shutil.copy(here + "/build/test-client", self.t + "/client")
        shutil.copy(sleeper, self.t + "/sleeper")
        for name, text in STANDINS.items():
            self.write(f"{self.bin}/{name}", f"#!/bin/sh\n{text}\n")
            os.chmod(f"{self.bin}/{name}", 0o755)
        self.write(self.t + "/mac", "27.3.1\n"), self.write(self.t + "/arm", "1\n"), self.write(self.t + "/models", "gemma4:e4b-mlx abc\n"), self.write(self.t + "/log", "")
        self.env = {"HOME": self.home, "PATH": self.bin + ":/usr/bin:/bin:/usr/sbin:/sbin", "T": self.t, "SHELL": "/bin/zsh", "TMPDIR": self.t,
                    "BLOOD_DRIVE_INSTALL_DIR": self.target, "DEVELOPER_DIR": self.t + "/tools"}
        subprocess.run([self.bin + "/make-blood"], env=self.env, check=True)

    def write(self, path, text):
        with open(path, "w") as f:
            f.write(text)

    def flag(self, name, on=True):
        self.write(f"{self.t}/{name}", "") if on else os.remove(f"{self.t}/{name}")

    def run(self, *args, **env):
        """Without a terminal."""
        p = subprocess.run([self.repo + "/install.sh", *args], env={**self.env, **env}, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60, start_new_session=True)
        return p.returncode, p.stdout + p.stderr

    def talk(self, answers, *args):
        """In a terminal. `answers` maps a part of a question to what the person types."""
        pid, fd = pty.fork()
        if pid == 0:
            os.execve(self.repo + "/install.sh", ["install.sh", *args], self.env)
        out, seen, end = "", 0, time.time() + 60
        while time.time() < end:
            if not select.select([fd], [], [], 0.2)[0]:
                continue
            try:
                data = os.read(fd, 65536)
            except OSError:
                break
            if not data:
                break
            out += data.decode()
            if out[seen:].rstrip(" ").endswith("[y/N]"):
                question = out[seen:]
                seen = len(out)
                os.write(fd, (next((a for q, a in answers.items() if q in question.splitlines()[-1]), "n") + "\n").encode())
        code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
        os.close(fd)
        return code, out

    def log(self):
        return open(self.t + "/log").read()

    def version(self, app=APP):
        return plistlib.load(open(f"{self.target}/{app}/Contents/Info.plist", "rb"))["CFBundleShortVersionString"]

    def works(self):
        return subprocess.run([self.home + "/.local/bin/blood-drive", "ping"], env=self.env, capture_output=True).returncode == 0

    def pids(self):
        lines = subprocess.run(["ps", "-axww", "-o", "pid=,comm="], capture_output=True, text=True).stdout.splitlines()
        return {l.split(None, 1)[1][len(self.t) + 1:]: int(l.split()[0]) for l in lines if self.t + "/" in l}

    def tree(self, *roots):
        """Every file with its content or link, to see that nothing changed."""
        out = {}
        for root in roots:
            for folder, dirs, files in os.walk(root):
                for f in files + dirs:
                    p = os.path.join(folder, f)
                    out[p] = os.readlink(p) if os.path.islink(p) else open(p, "rb").read() if os.path.isfile(p) else ""
        return out

    def end(self):
        for pid in self.pids().values():
            os.kill(pid, signal.SIGKILL)
        os.chmod(self.t + "/Apps", 0o755)
        shutil.rmtree(self.t)


def test_check_changes_nothing(m):
    before = m.tree(m.home, m.repo, m.t + "/Apps")
    code, out = m.run("--check")
    assert code == 0 and "Installing 0.1.0" in out and "MISSING" not in out and "Nothing was changed" in out, out
    assert m.tree(m.home, m.repo, m.t + "/Apps") == before and m.log() == "ollama list\n", m.log()


def test_each_missing_part_is_named_at_once(m):
    m.write(m.t + "/mac", "14.6"), m.write(m.t + "/arm", ""), m.flag("no-tools"), shutil.rmtree(m.home + "/.blood"), m.flag("no-xcode"), m.flag("no-ollama")
    for args in ([], ["--check"]):
        code, out = m.run(*args)
        assert code == 1 and out.count("MISSING") == 4 and all(w in out for w in ["macOS 15", "Intel", "xcode-select --install", "--install-blood", "apps.apple.com", "Open the Ollama app"]), out
    assert "curl" not in m.log() and not os.path.exists(m.target) and not os.path.exists(m.repo + "/build")
    # The voice app is a must only for a person who asked for it.
    m.write(m.t + "/mac", "26.0"), m.write(m.t + "/arm", "1"), m.flag("no-tools", False), subprocess.run([m.bin + "/make-blood"], env=m.env)
    assert m.run("--check")[0] == 0 and m.run("--check", "--voice")[0] == 1
    os.remove(m.bin + "/ollama")
    assert "https://ollama.com" in m.run("--check")[1]


def test_without_a_terminal_nothing_is_downloaded(m):
    m.write(m.t + "/models", ""), shutil.rmtree(m.home + "/.blood")
    code, out = m.run()
    assert code == 1 and "--install-blood" in out and "140 MB" in out and "curl" not in m.log(), out
    code, out = m.run("--install-blood")
    assert code == 0 and "installer --version 0.0.26" in m.log() and "https://blood-lang.org/install.sh" in m.log(), out
    assert "ollama pull" not in m.log() and "swift" not in m.log() and "9.5 GB" in out and "--voice" in out and not os.path.exists(m.agent), out
    code, out = m.run("--voice", "--get-model", "--start-at-login")
    assert code == 0 and "ollama pull gemma4:e4b-mlx" in m.log() and "swift build" in m.log() and os.path.exists(m.agent), out
    assert m.version(VOICE) == "0.1.0"


def test_a_failed_download_changes_nothing(m):
    shutil.rmtree(m.home + "/.blood"), m.flag("no-net")
    code, out = m.run("--install-blood")
    assert code == 1 and "could not be installed" in out and not os.path.exists(m.target), out


def test_in_a_terminal_it_asks(m):
    m.write(m.t + "/models", ""), shutil.rmtree(m.home + "/.blood")
    code, out = m.talk({})
    assert code == 1 and "Download Blood" in out and "140 MB" in out and "curl" not in m.log() and not os.path.exists(m.target), out
    code, out = m.talk({"Download Blood": "y"})
    assert code == 0 and all(q in out for q in ["Build the voice app", "9.5 GB?", "when you log in?", "6 times 7"]), out
    assert "pull" not in m.log() and "swift" not in m.log() and not os.path.exists(m.agent) and m.works()
    code, out = m.talk({"voice app": "yes", "AI model": "y", "log in": "Y"})
    assert code == 0 and "pull" in m.log() and os.path.exists(m.agent) and os.path.exists(f"{m.target}/{VOICE}"), out


def test_install_again_and_update(m):
    m.write(m.rc, "export A=1")
    code, out = m.run()
    assert code == 0 and m.works() and sorted(os.listdir(m.target)) == [APP, "blood-drive"], out
    assert os.readlink(m.home + "/.local/bin/blood-drive") == m.target + "/blood-drive"
    rc = open(m.rc).read()
    assert rc == f'export A=1\n{START}\nexport PATH="$HOME/.local/bin:$PATH"\n{END}\n', rc
    assert "System & App Protection Override" in out and "covers your entire Mac" in out and "quit; sleep 1" in out and "not proven" in out and "x-apple" in m.log()
    # The same code again: nothing is replaced, and the same process goes on.
    pids, log = m.pids(), m.log()
    code, out = m.run()
    assert code == 0 and "same as the installed one" in out and m.pids() == pids and open(m.rc).read() == rc and "open" not in m.log()[len(log):], out
    # New code.
    m.write(m.repo + "/VERSION", "0.2.0\n")
    code, out = m.run("--start-at-login")
    assert code == 0 and "Updating 0.1.0 to 0.2.0" in out and "permission again" in out and m.version() == "0.2.0" and m.works() and m.pids() != pids, out
    assert sorted(os.listdir(m.target)) == [APP, "blood-drive"] and open(m.rc).read() == rc and open(m.settings).read() == "{}"
    # The login start stays one file, also without the option.
    agent = plistlib.load(open(m.agent, "rb"))
    assert agent["ProgramArguments"] == ["/usr/bin/open", "-g", f"{m.target}/{APP}"] and agent["RunAtLoad"] and "KeepAlive" not in agent
    assert m.run()[0] == 0 and len(os.listdir(os.path.dirname(m.agent))) == 1


def test_a_path_that_is_there_is_not_added(m):
    assert m.run(PATH=f"{m.env['PATH']}:{m.home}/.local/bin")[0] == 0 and not os.path.exists(m.rc)


def test_the_old_alias(m):
    m.write(m.t + "/dot", f"# mine\n{BROKEN}\n  {BROKEN}\nalias x=y\n")
    os.symlink(m.t + "/dot", m.rc)
    code, out = m.run()
    lines = open(m.rc).read().splitlines()
    assert code == 0 and lines[:4] == ["# mine", RIGHT, "  " + BROKEN, "alias x=y"] and "Corrected one line" in out and os.path.islink(m.rc), lines
    before = open(m.rc).read()
    code, out = m.run()
    assert "Corrected" not in out and open(m.rc).read() == before


def test_a_failed_build_keeps_the_old_one(m):
    m.run("--voice")
    pids, before = m.pids(), m.tree(m.target)
    m.write(m.repo + "/VERSION", "0.2.0")
    for flag in ("no-build", "no-voice-build"):
        m.flag(flag)
        code, out = m.run()
        assert code == 1 and "was not changed" in out and m.tree(m.target) == before and m.pids() == pids and m.works(), out
        m.flag(flag, False)
    for bad in ("", "1.0", "0.1.0\n0.2.0\n", "$(id)"):
        m.write(m.repo + "/VERSION", bad)
        code, out = m.run()
        assert code == 1 and "VERSION is missing or wrong" in out and m.tree(m.target) == before, (bad, out)


def test_a_version_that_does_not_start_goes_back(m):
    m.run("--voice")
    before = m.tree(m.target)
    subprocess.run([m.bin + "/open", f"{m.target}/{VOICE}"], env=m.env)
    m.write(m.repo + "/VERSION", "0.2.0\n"), m.flag("no-start")
    code, out = m.run()
    assert code == 1 and "does not start" in out and "It runs again" in out and m.tree(m.target) == before and m.works(), out
    time.sleep(0.2)
    assert any(VOICE in p for p in m.pids()), m.pids()
    # Without an old one, nothing stays.
    m.run("--uninstall", "--yes")
    code, out = m.run()
    assert code == 1 and not os.path.exists(m.target) and not os.path.lexists(m.home + "/.local/bin/blood-drive"), out


def stop_at(m, what, how):
    """`how` runs in place of the first mv of a path with `what`."""
    m.write(m.bin + "/mv", f'#!/bin/sh\ncase "$1" in *{what}*) if [ ! -e "$T/moved" ]; then touch "$T/moved"; {how}; fi ;; esac\nexec /bin/mv "$@"\n')
    os.chmod(m.bin + "/mv", 0o755)


def test_a_stop_halfway(m):
    m.run("--voice")
    before = m.tree(m.target)
    for version, (what, how) in enumerate([("version/blood-drive", "exit 1"), ("version/Blood*Drive.app", "exit 1"), ("version/blood-drive", "kill -TERM -$(ps -o pgid= -p $$ | tr -d ' '); sleep 1")], 2):
        m.write(m.repo + "/VERSION", f"0.{version}.0"), stop_at(m, what, how)
        # The command changes too.
        open(m.t + "/client", "ab").write(b"x")
        code, out = m.run()
        assert code != 0 and os.path.exists(m.t + "/moved") and m.tree(m.target) == before and m.works(), (what, how, code, out)
        os.remove(m.t + "/moved")
    # After a loss of power, the next run puts the old one back first. This one then fails to build nothing new.
    m.write(m.repo + "/VERSION", "0.9.0"), stop_at(m, "version/blood-drive", "kill -9 -$(ps -o pgid= -p $$ | tr -d ' '); sleep 1")
    code, _ = m.run()
    assert code == -9 and os.path.exists(f"{m.target}/{OLD}/items")
    os.remove(m.bin + "/mv")
    code, out = m.run()
    assert code == 0 and "stopped halfway" in out and m.version() == m.version(VOICE) == "0.9.0" and sorted(os.listdir(m.target)) == [VOICE, APP, "blood-drive"] and m.works(), out


def test_a_stop_in_a_first_install_leaves_other_files(m):
    os.makedirs(m.target)
    m.write(m.target + "/mine.txt", "x"), stop_at(m, "version/blood-drive", "exit 1")
    code, out = m.run()
    assert code == 1 and os.listdir(m.target) == ["mine.txt"], os.listdir(m.target)


def test_a_folder_that_can_not_be_written(m):
    os.chmod(m.t + "/Apps", 0o555)
    code, out = m.run()
    assert code == 1 and "Permission to write" in out and "sudo" not in out and "blood" not in m.log(), out


def test_another_copy_is_left_alone(m):
    m.run()
    m.write(m.repo + "/VERSION", "0.2.0")
    subprocess.run([m.target + "/blood-drive", "quit"], env=m.env, capture_output=True)
    other = subprocess.Popen([m.t + "/server"], env=m.env)
    time.sleep(0.3)
    code, out = m.run()
    assert code == 1 and "Another copy" in out and other.poll() is None and m.version() == "0.1.0", out


def test_uninstall(m):
    m.write(m.rc, "export A=1\n")
    m.run("--voice", "--start-at-login")
    before = m.tree(m.target)
    code, out = m.run("--uninstall")
    assert code == 1 and "--yes" in out and m.tree(m.target) == before
    assert m.talk({}, "--uninstall")[0] == 0 and m.tree(m.target) == before
    m.write(m.target + "/mine.txt", "x")
    code, out = m.talk({"Remove them?": "y"}, "--uninstall")
    assert code == 0 and os.listdir(m.target) == ["mine.txt"] and not os.path.exists(m.agent) and not os.path.lexists(m.home + "/.local/bin/blood-drive"), out
    assert open(m.rc).read() == "export A=1\n" and open(m.settings).read() == "{}" and m.pids() == {} and "Keychain" in out, (open(m.rc).read(), m.pids())
    # Again, and with a link that belongs to something else.
    os.symlink("/usr/bin/true", m.home + "/.local/bin/blood-drive")
    assert m.run("--uninstall", "--yes")[0] == 0 and os.path.islink(m.home + "/.local/bin/blood-drive")


def test_the_page_for_each_macos(m):
    for mac, page in [("15.7", "Accessibility. Turn on"), ("26", "Accessibility. Turn on"), ("27.0", "Device Control and Data Access"), ("27.2.1", "Device Control and Data Access"), ("27.3", "Protection Override"), ("28.0", "Protection Override")]:
        m.write(m.t + "/mac", mac)
        code, out = m.run()
        assert code == 0 and page in out, (mac, out)
        m.run("--uninstall", "--yes")


def test_the_last_check(m):
    fake = '#!/bin/sh\necho "$*" >> "$T/log"\ncase "$*" in ping) grep -q "^open -g" "$T/log" ;; "open Calculator") echo "opened Calculator, process ID 7" ;; 7) echo "1 AXButton Clear"; echo "1 AXStaticText $(cat "$T/shown")" ;; esac\n'
    for shown, code in [("42", 0), ("642", 1), ("40", 1)]:
        m.write(m.t + "/log", ""), m.write(m.t + "/shown", shown), m.write(m.t + "/client", fake), os.chmod(m.t + "/client", 0o755)
        got, out = m.talk({"6 times 7": "y"})
        assert got == code and ("It works" in out) == (code == 0), out
        # Started once to install, and once more after the person gave the permission.
        assert m.log().count("open -g") == 2 and m.log().rindex("open -g") < m.log().index("open Calculator"), m.log()
        assert "7 press Clear\n7\n7 press 6 Multiply 7 Equals" in m.log(), m.log()


def test_bad_options(m):
    for args in (["--sudo"], ["now"], ["--check", ""]):
        code, out = m.run(*args)
        assert code == 2 and "usage:" in out, out
    assert m.run("--help")[0] == 0 and m.run(BLOOD_DRIVE_INSTALL_DIR="here")[0] == 2 and m.log() == ""


if __name__ == "__main__":
    folder = tempfile.mkdtemp()
    sleeper = folder + "/sleeper"
    subprocess.run(["cc", "-x", "c", "-", "-o", sleeper], input=b"#include <unistd.h>\nint main(void) { sleep(60); return 0; }", check=True)
    failed = 0
    for name, test in list(globals().items()):
        if not name.startswith("test_") or (sys.argv[1:] and name not in sys.argv[1:]):
            continue
        m = Mac()
        try:
            test(m)
            print("ok  ", name)
        except Exception as e:
            failed += 1
            print("FAIL", name + ":", type(e).__name__, e)
        finally:
            m.end()
    shutil.rmtree(folder)
    sys.exit(failed > 0)

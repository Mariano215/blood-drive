# The download and its updates

`package.sh` makes one `Blood Drive.app` with everything in it, and a disk image. The first release with it is 0.2.1.
`install.sh` still builds the two apps from the code, and works as before.

## What is in the app

| Part | What it does |
|---|---|
| `Contents/MacOS/Blood Drive` | Starts the two programs below, and is the name that macOS shows for a permission |
| `Contents/Helpers/blood_drive` | The background app |
| `Contents/Helpers/blood-drive` | The command |
| `Contents/Helpers/Blood Drive Voice.app` | The voice app, with [Sparkle](https://sparkle-project.org), which installs updates |

One Accessibility permission for `Blood Drive.app` also covers the background app inside it, and stays after an update.
The test is in [permission-test.md](permission-test.md).

## The permission

A running program can miss a permission that it got after its start. So while the permission is missing, the launcher starts
`blood_drive allowed` every 3 seconds, and every 30 seconds after 10 minutes. This short program is a child of the launcher, as the
background app is, so macOS should answer both the same way. After a yes, the launcher sends `quit_idle` and starts a new background app.
With the permission there, nothing looks any more, until macOS refuses an app by voice.

A new child was enough in one try with a real permission, on macOS 27.2 with the signed version 0.2.1: the launcher noticed it after about
a second. A first permission for 0.2.1 on macOS 27.3 or later is not tested. If a new child is not enough there, the window has a button that restarts all of Blood Drive.

## An update

1. Once a day, the voice app asks GitHub for the number of the newest version. It downloads nothing else.
2. After a click on Update Now, Sparkle gets the list `appcast.xml` and the disk image, and checks the signature of each.
3. The app copies itself to `Previous version` in its private folder, and a small watcher starts from that copy.
4. Sparkle replaces the app and opens the new version.
5. If the new version does not work within 90 seconds, the watcher puts the copy back and says so.

With the real releases, steps 1 to 4 worked from 0.2.0 to 0.2.1, from 0.3.0 to 0.3.1 and from 0.3.1 to 0.4.0, on macOS 27.3.1, and from 0.4.0 to 0.5.0 on a MacBook Pro. Step 5 is tested only by `./update_test.py`.

The private update key signs the list and the disk image. If it is lost, no installed app takes an update again,
and each person must download the new version by hand. Keep a copy of it in a safe place that is not this Mac.

## A release

Each step stops with a message if something is missing.

```sh
SIGN_IDENTITY=9B2CA68FFCFFB3EE83A148388635D080EEF549F9 UPDATE_KEY="PUBLIC KEY" ./package.sh
./package.sh notarize --send-to-apple --keychain-profile blood-drive-notary
./package.sh appcast
```

| Name in the keychain | What it is |
|---|---|
| `9B2CA68FFCFFB3EE83A148388635D080EEF549F9` | SHA-1 of the Developer ID Application certificate, valid until January 28, 2028. An older one has the same name, so use the SHA-1 |
| `blood-drive` | Account of the update key |
| `blood-drive-notary` | Profile with the login for Apple's check |

Then put `Blood-Drive-VERSION.dmg` and `appcast.xml` from `build/download` in the release with the tag `vVERSION`.
Versions 0.2.0 and 0.2.1 went through all three steps on December 29, 2026, and 0.3.0, 0.3.1, 0.4.0 and 0.5.0 on December 30. Apple accepted all of them without a warning.
Answer a password question of macOS within a few minutes. After that, `codesign` stops with `timestamps differ`.

`./update_test.py` tests the update from the click to the new version, with a throwaway key and a web server on this Mac.

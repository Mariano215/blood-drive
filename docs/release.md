# The download and its updates

`package.sh` makes one `Blood Drive.app` with everything in it, and a disk image. Nobody can download it yet.
`install.sh` still builds the two apps from the code, and works as before.

## What is in the app

| Part | What it does |
|---|---|
| `Contents/MacOS/Blood Drive` | Starts the two programs below, and is the name that macOS shows for a permission |
| `Contents/Helpers/blood_drive` | The background app |
| `Contents/Helpers/blood-drive` | The command |
| `Contents/Helpers/Blood Drive Voice.app` | The voice app, with [Sparkle](https://sparkle-project.org), which installs updates |

**Not tested yet:** that one Accessibility permission for `Blood Drive.app` also covers the background app inside it.

## An update

1. Once a day, the voice app asks GitHub for the number of the newest version. It downloads nothing else.
2. After a click on Update Now, Sparkle gets the list `appcast.xml` and the disk image, and checks the signature of each.
3. The app copies itself to `Previous version` in its private folder, and a small watcher starts from that copy.
4. Sparkle replaces the app and opens the new version.
5. If the new version does not work within 90 seconds, the watcher puts the copy back and says so.

The private update key signs the list and the disk image. If it is lost, no installed app takes an update again,
and each person must download the new version by hand. Keep a copy of it in a safe place that is not this Mac.

## A release

Each step stops with a message if something is missing.

```sh
SIGN_IDENTITY="Developer ID Application: ..." UPDATE_KEY="PUBLIC KEY" ./package.sh
./package.sh notarize --send-to-apple --keychain-profile NAME
./package.sh appcast
```

Then put `Blood-Drive-VERSION.dmg` and `appcast.xml` from `build/download` in the release with the tag `vVERSION`.
**Not tested yet:** the first two steps with a real certificate, and Apple's answer.

`./update_test.py` tests the update from the click to the new version, with a throwaway key and a web server on this Mac.

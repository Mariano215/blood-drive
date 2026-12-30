# Blood Drive 0.2.1

Blood Drive is now a normal Mac download. You no longer have to build it yourself.

## Install

1. Download `Blood-Drive-0.2.1.dmg` below.
2. Open it, drag **Blood Drive** to **Applications**, and open it from there.
3. A window shows how to give it its permission in System Settings, and opens the right page. It notices the permission by itself, so you don't have to restart anything. The [README](https://github.com/Mariano215/blood-drive#give-the-permission) shows the page for your macOS.

It needs an Apple silicon Mac with macOS 15 or later. Plain English requests and local voice also need [Ollama](https://ollama.com) and an AI model of about 9.5 GB.

## If you have version 0.1

Your version can only open this page, so you make this move by hand, once:

1. Download and open the new app, as above.
2. Its window says that the Blood Drive you built yourself is still there. Click **Replace…**. Your settings, records and API keys stay.
3. In System Settings, remove the old **Blood Drive** entry, and give the new app its permission. Allow the microphone again when macOS asks.

macOS asks again because the new app has another signature. Later versions will have the same one, so this should be the last time. To be safe, copy the folder `/Applications/Blood Drive` before you start.

## What is new

- One app, **Blood Drive**, in place of two. One permission covers all of it.
- Signed by the developer and checked by Apple for malicious software.
- A window shows what to allow in System Settings, and goes away when the permission is there.
- If macOS refuses an app, the voice says so and the window names the app.
- **Settings** can set up the `blood-drive` command in Terminal. It says what it will change first.
- **Update Now** installs later versions with one click. Nothing is downloaded before you click. If a new version doesn't start, the old one comes back.
- You can still build it from source, as before.

## What was tested

- On one Mac with macOS 27.2, once, with this download: the move from version 0.1, noticing the new permission without a restart, and buttons in Calculator by voice.
- On the same Mac, with test copies that had another certificate: a one-click update that kept both permissions.
- On another Mac with macOS 27.3.1, with version 0.2.0, which was never published: buttons in Calculator by voice, but only after a restart of Blood Drive by hand.
- In automatic tests with a small stand-in app: damaged or wrongly signed updates, a loss of power during an update, going back to the old version, and a permission that comes while Blood Drive runs.

## Not tested yet

- This version on macOS 27.3.1.
- **Update Now** with a real download, and going back to the old version outside of the automatic tests.
- A Mac that never had Blood Drive, and macOS 15 to 27.1.
- The start after a restart of the Mac.

This is still early software. It has been tried in very few apps, and by voice it presses buttons only in Calculator. Don't use it for anything you can't undo.

SHA-256 of the disk image: `82b4ff58f58146c97b18c3d73aba0ae1ed3378c68098035f64a1d5f2dd6cf1cf`

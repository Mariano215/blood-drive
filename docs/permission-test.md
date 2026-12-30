# The permission test

Does one permission for the downloaded app cover the background app inside it, and does it stay after an update?
Only a person can test that. `permission_test.py` makes "Blood Drive Test", with its own name, identifier and folder.
The installed Blood Drive keeps its permission and settings.

## Before

1. `./package.sh`
2. `SIGN_IDENTITY="Apple Development: ..." ./permission_test.py build`, then the same with `rehearse`.
   macOS can ask if `codesign` may use the key.
3. `./permission_test.py install`, `serve` in another terminal, and `open`.

## With the person

| Step | Good | If not |
|---|---|---|
| 1. In System Settings > Privacy & Security, on the page for this macOS (see the README), click **+**, choose `/Applications/Blood Drive Test.app` and turn it on | The list shows Blood Drive Test | Stop and look at what the page says |
| 2. `open`, then `sum`. Click Yes when Blood Drive asks about Calculator | Calculator shows 42: **one permission covers the inner app** | "not allowed": it does not. See the other design below |
| 3. Look at the small window and at Settings | Nothing is cut off, and the small window has Update Now | Take a picture |
| 4. Start Talking, allow the microphone, then Stop Talking | macOS asks once, for the test app | Note the text |
| 5. Click **Update Now** once | The app ends, version 0.9.3 opens, and nothing else asks. `state` says 0.9.3 | If macOS asks about managing apps, note the text and which app it names. After 90 seconds the old version must be back |
| 6. `sum`, without a change in System Settings | 42: **the permission stays after an update** | It is off or refused: each update would need the person again |
| 7. Start Talking again, then Stop Talking | No question about the microphone | It asks each time: the voice app is seen as a new one |

Then `clean`, and the person removes Blood Drive Test from the pages in System Settings.

This tests an Apple Development certificate. A Developer ID certificate has another requirement, but it works the same way:
it names the team and the identifier, not the file. The permission and the update worked with the real releases, see below.

## Results

December 29, 2026, macOS 27.2, Apple Development certificate:

- One permission covers the inner app: without it, macOS refused, and with it, Calculator showed 42.
- After Update Now, 0.9.1 replaced 0.9.0, and the sum worked with no new permission.
- In 0.9.0 and 0.9.1, macOS refused the microphone without a question. It counts the voice app as a part of the outer app, which had no right
  for the microphone. `package.sh` now gives it that right, and stops if it is missing.
- With that right, macOS asked once in 0.9.2. After the update to 0.9.3, the microphone worked with no new question.
- No other question of macOS appeared during the first update.

December 29, 2026, macOS 27.2, Developer ID certificate, the real version 0.2.1: one permission covered the inner app, without a restart by
hand, and pressing buttons in Calculator by voice worked.

December 30, 2026, macOS 27.3.1, Developer ID certificate: Update Now replaced the real 0.2.0 with the published 0.2.1. macOS asked for no
permission again, and Calculator showed 42 by voice right after.

## What can disturb

- A second icon in the menu bar and a second Fang appear, and windows come to the front.
- Calculator opens, and its number is cleared.
- Start Talking loads the speech models and the AI model in Ollama, and Blood Drive says something aloud if it hears you.
- The stop shortcut can belong to only one talk. Don't talk to the installed Blood Drive during the test.
- Sparkle can show a small progress window during the update.
- Settings can ask for a key in the keychain if you choose Gemini there. Leave that page alone.

## If one permission does not cover the inner app

`blood_drive` becomes the main program of the outer app, as in the source build, where the permission works. It then opens
the voice app itself, and the launcher goes away. The cost: opening the app again while it runs shows no window, only the icon.

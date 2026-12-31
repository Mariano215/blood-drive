# Blood Drive 0.5.0

You can now start a talk with a keyboard shortcut in any app, answer Blood Drive's questions by keyboard, and allow your everyday apps in one window.

## Install or update

- **You have 0.2.1 or later:** click **Update Now** when Blood Drive shows the new version. Your permissions should stay.
- **You use Blood Drive with an assistant such as Claude:** start a new session in it after the update.
- **You have 0.1, or no Blood Drive:** download `Blood-Drive-0.5.0.dmg` below, drag **Blood Drive** to **Applications**, and open it from there. More is in the [README](https://github.com/Mariano215/blood-drive#install).

It needs an Apple silicon Mac with macOS 15 or later.

## What is new

- **A talk shortcut: Control+Option+B, in any app.** Press it once to start a talk, which starts quickly, and once to stop. Or hold it while you talk, and let go. Blood Drive then stops listening, answers, and the talk ends by itself. You can choose other keys or turn it off in **Settings**. It needs no new permission.
- **One window for everyday apps.** At the first start, Blood Drive asks once about apps such as Calculator, Notes and Calendar, so it doesn't have to ask about each one later. Browsers, mail and chat apps are in the list too, but not marked, because they show what other people wrote. If you used Blood Drive before, you see only the apps that you have not allowed yet.
- **Answers by keyboard.** When Blood Drive asks you something, press Control+Option+A to bring the question to the front. Tab moves between No and Yes, Return answers, and Escape is No. The window never takes the keyboard by itself, and it refuses keys that another program sends.
- **Codex and Grok Build can use Blood Drive,** as Claude can. The page in **Settings** is now named **Assistants**. It shows what leaves your Mac before it connects anything. A Yes for one assistant does not count for another. If Codex is set to never ask you, it refuses what Blood Drive would do: start it with `codex -a on-request`, or see [Let Claude, Codex or Grok Build use Blood Drive](https://github.com/Mariano215/blood-drive/blob/main/docs/assistants.md).
- **The local Kokoro voices say numbers and many app names right.** Before, they said "ex" for each number.

## Better

- **A short word at the start of a sentence, such as "Quit" or the name of an app, gets lost less often** when you pause after it.
- **It asks if "quit" was not clear.** It often hears "with" or "quick" instead of "quit". If the name of an open app follows, and nothing else, it now asks "Do you want me to close Xcode?". It still misses many of these requests. **"Close" works better than "quit",** so say "Close Xcode".

## Fixed

- **Stop now also stops what you just said.** If you stopped a talk right after a request, Blood Drive could still be turning your words into text, and then do what you asked, after the stop. Now it does nothing.

## What we tried, and what we did not

- **By hand, on one Mac with macOS 27.3.1:** a question answered with Control+Option+A, Tab and Return on a real keyboard. Typing in another app answered nothing.
- **By hand, on the same Mac, with a test copy of this version in local mode:** the talk shortcut with a tap and with a hold. By voice, Blood Drive opened Calculator, worked out 47 times 6 and, after its question, closed it.
- **By hand, with the same test copy:** Codex 0.180.0 opened Calculator, after a question of Blood Drive, and worked out 38 times 7. This was with `codex -a on-request`. With Codex set to never ask, it refused to open Calculator.
- **By hand, with the signed 0.5.0 installed on the same Mac:** the talk shortcut, a sum in Calculator by voice, and closing Calculator after a question, which was answered with the mouse.
- **By hand, once, on a MacBook Pro:** the update from 0.4.0 to this version with **Update Now**.
- **Only in automatic tests, or with computer voices:** the everyday apps window, **Connect…** for Codex and Grok Build, the new way of saying numbers and names, the question after "quit", the fix for Stop, and a second talk right after the first one.

**Not tested yet:**

- How fast the microphone starts after a real key
- Holding the key with the real Gemini service
- Answers by keyboard in the app itself. The test by hand was with the question window alone.
- Answers by keyboard on any macOS other than 27.3.1
- VoiceOver
- Codex with any app other than Calculator, and Grok Build with real work in an app
- **Connect…** for Claude Code

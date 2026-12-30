# Blood Drive 0.4.0

Blood Drive can now open and close apps by voice, and do tasks in any app that you allow. It also asks before more kinds of risky actions.

## Install or update

- **You have 0.2.1 or later:** click **Update Now** when Blood Drive shows the new version. Your permissions should stay. If the update stays at "installing" for more than a minute, quit Blood Drive in the menu bar. The update should then go on, and the app should open again. This version fixes that problem for later updates.
- **You use Blood Drive with Claude:** start a new Claude session after the update.
- **You have 0.1, or no Blood Drive:** download `Blood-Drive-0.4.0.dmg` below, drag **Blood Drive** to **Applications**, and open it from there. More is in the [README](https://github.com/Mariano215/blood-drive#install).

It needs an Apple silicon Mac with macOS 15 or later.

## What is new

- **It closes apps.** Say "Close Comfy Desktop". Blood Drive asks on the screen every time, because work that is not saved can be lost. It never forces an app to end.
- **It does tasks by voice in any app that you allow,** not only in Calculator. For example: "Write a note that says buy milk."
- **It knows the names that people say.** "ComfyUI" and "Comfy" both find Comfy Desktop. If it is not sure, it asks what you mean.
- **You can add an app yourself** in **Settings > Safety and Privacy**, from any folder, with other names that you say for it.
- **You can allow an app that is blocked from the start,** such as Terminal, with **Allow…** on the same page. You see a warning first. AI assistants and cloud models can never use these apps.
- **Percent works in Calculator.** "5400 times 20 percent" gives 1080, and Blood Drive says the sum that it pressed.
- **You can connect Claude in Settings.** Choose **Claude**, then **Connect…**. It shows what leaves your Mac before it connects anything.
- **Quit Blood Drive ends all of it.** Before, **Quit Voice** left the background part running. If Claude is connected, it can start the background part again when it needs it, without the voice and the microphone.

## Safer

- It also asks before **Replace**, **Revert**, **Reset**, **Restore**, **Format**, **Restart**, **Shut Down**, **Log Out** and **Sign Out**, in every app.
- It asks before anything in the **Services** menu.
- A cloud model that you use for typed requests now has the same limits as an assistant such as Claude. It needs its own Yes for each app.
- It no longer replaces a text of several lines when you only say "put" or "write". It can't add to such a text yet, and says so.
- The usage records now show which way a request went and how it ended. They still never have what you say or type.

## What we tried, and what we did not

- **By hand, by voice, with test copies on one Mac with macOS 27.3.1:** opening and closing Comfy Desktop, closing Xcode and Calculator, and 5400 times 20 percent in Calculator. Also **Add App…** with DaVinci Resolve, which then opened and closed by voice, and **Quit Blood Drive**.
- **Only in automatic tests:** longer tasks by voice in other apps, **Allow…** for a blocked app, your own other names for an app, the new questions, the limits for cloud models, and the fix for the update.
- **By hand, with the signed 0.4.0 on the same Mac:** the install over 0.3.0, and **Connect…** for the Claude app. Claude then worked out 6 times 7 in Calculator through Blood Drive.
- **By hand, once, on a MacBook Pro with macOS 27.3.1:** the update from 0.3.1 to 0.4.0 with **Update Now**. After it, Calculator closed by voice.
- **Not tried by hand yet:** **Connect…** for Claude Code.
- **It can mishear you.** In our tests with computer voices, it got most sentences right, but not all. One voice said "Xcode" and "DaVinci Resolve" in a way that it did not understand.

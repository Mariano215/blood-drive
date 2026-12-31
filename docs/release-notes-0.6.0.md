# Blood Drive 0.6.0

You can now do everyday things by voice in the app in front, without waiting for the AI model and with far fewer questions. We tried this mostly in Safari and Gmail.

## Install or update

- **You have 0.2.1 or later:** click **Update Now** when Blood Drive shows the new version. This version needs no new permission of macOS.
- **You use Blood Drive with an assistant such as Claude:** start a new session in it after the update.
- **You have 0.1, or no Blood Drive:** download `Blood-Drive-0.6.0.dmg` below, drag **Blood Drive** to **Applications**, and open it from there. More is in the [README](https://github.com/Mariano215/blood-drive#install).

It needs an Apple silicon Mac with macOS 15 or later. Picking things without their exact names needs the free AI model for local voice.

## What is new

- **Everyday commands work at once.** "Go to gmail.com", "click Send", "select the second row", "scroll down", "go back", "new tab" and "type hello" need no AI model. They work in the app in front, or in the one that you name.
- **Web pages.** Blood Drive can click links and buttons in a web page, and open addresses in the browser that you name.
- **Numbers on the screen.** Say "show numbers", and then "click 12". If several things have the same name, the numbers come by themselves.
- **Windows.** "Put this window on the left", "maximize", "put Chrome and Notes side by side", "switch back". The places come from the Window menu that macOS gives each app.
- **Sound, music and the Mac.** "Set the volume to 50", "mute", "pause the music", "next song", "take a screenshot", "lock the screen", "what time is it".
- **Writing.** "Delete the last word", "delete this line", "new paragraph", "make it bold", "undo that".
- **You need no exact names.** Hold the talk key while you speak. "Select my account", "open the one about lunch" and "yeah, the first one" work: the free model on your Mac looks at the names in the window and picks the one that you mean. If two things fit, you see numbers. It says what it clicked.
- **Addresses in your own words.** "Enter the URL gmail.com", "I said gmail.com" and "Safari, go to Gmail" all open Gmail.
- **Write an email by voice.** In a new message: "to robin at example dot com", "the subject is lunch", "message: are you free on Friday", "change the subject to dinner", "send it". It reads each field again after typing. It does not send if the message is empty, or if it can't see who gets it. A spoken address is often heard wrong, so it is read back. Check it before you send, and say "change the number to 215" or "change email to gmail" to correct it.
- **You can correct it.** "Go to gmail.com", then "no, in Chrome".
- **Fewer questions.** When you name an app, or it is in front while you speak, Blood Drive no longer asks if it may use it. Your clear words are enough for "close Safari" or "click Send". It still asks before it buys, deletes, replaces or restarts something, before it changes a setting of the Mac or gives a permission, and before each risky step that the AI model chooses. Blocked apps stay blocked, and nothing changes for AI assistants.
- **Yes by voice.** When it asks about something that you wanted, hold the talk key and say yes or no.

## What changes for you

- **Fewer questions also means fewer stops.** By voice, "click Send" and "close Safari" now happen at once. A word that was heard wrong can do something that you did not want. The stop keys are Control+Option+Escape.
- **It says less that is not true.** If nothing was typed or clicked, a spoken answer may no longer say that it was, or that it will be.

## Good to know

- The words are English only.
- Something without a name can only be clicked by its number, and some apps show Blood Drive nothing at all.
- "Play" and "pause" press the same key as the one on your keyboard, so "play" pauses music that already plays.
- With Gemini voice, questions still need a click or the keyboard.

## What we tried, and what we did not

- **By voice, with test copies, in Safari and Gmail on one Mac with macOS 27.3.1:** opening gmail.com, opening the first and second email, choosing an account, Continue, scrolling, folders, and a spoken "yes" to a question of Blood Drive.
- **By voice, twice, writing an email in Gmail in Safari:** the first mail went out without its message, and Blood Drive said that the message was there. After a fix, the second mail arrived with the right subject and message. The address was heard wrong that time ("two one five" as "two and five", and "Gmail" as "email") and was corrected by hand.
- **In the second try,** a click by its number on the screen worked too. But Blood Drive twice said that it would do something and did nothing. That is fixed, but only tested automatically since then.
- **Only in automatic tests, or not noted in our tries:**
  - Windows: left, right, maximize, side by side, "switch back".
  - Sound, music, brightness, the lock, screenshots, and questions such as "what time is it".
  - Writing: "delete the last word", "delete this line", "new paragraph", "make it bold", "undo that", "type hello".
  - "New tab", "select the second row", "show numbers", and "no, in Chrome" as a correction. "Go back" was sent once, but we did not check the page after it.
  - Email: changing the subject, correcting an address by voice, and not sending a mail that is empty or shows nobody who gets it.
  - "OK Safari" to open an app, and "close email" to go back to the list.

**Not tested yet:** Gmail in Chrome for writing an email, other mail apps, the signed 0.6.0, the update from 0.5.0 with **Update Now**, and a Mac that never had Blood Drive.

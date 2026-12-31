![Blood Drive. Fang, a red drop with fangs and bat wings.](design/brand/readme-header.png)

# Blood Drive

Blood Drive is a free Mac app that presses buttons in other apps by name. Your pointer stays where you left it.

You can talk to it, and it talks back. Interrupt it whenever you like.

> **Early software.** It has been tested on two Macs, in few apps. [What works, and what doesn't](#what-works-and-what-doesnt) says it plainly. It is written in [Blood](https://github.com/anomalyco/blood), a language labeled early pre-alpha. Expect things to break, and don't use it for anything you can't undo.

https://github.com/user-attachments/assets/a151d623-594d-411e-8e47-5e9acd5ab71c

This video is animated, not a recording of the app. The narrator is an AI copy of Mariano's voice.

<details>
<summary><b>Watch the longer version (89 seconds)</b></summary>

https://github.com/user-attachments/assets/5b822e54-2159-4e2a-ab55-bb7c415bb793

Also animated, with the same AI voice. It shows typing, privacy, costs and limits.

</details>

## What it does

- **Presses buttons by name.** It uses the Mac's Accessibility features, not pictures of the screen.
- **Stays in the background.** Other programs on your Mac can send it requests through a private local socket.
- **Follows plain English.** Type a request such as "What is 12 times 9? Use Calculator", and an AI model picks the steps: a local one, or Claude if you choose it.
- **Asks first.** It asks before it uses an app for the first time, unless you name the app when you speak, or it is in front. At the first start, one window asks about everyday apps together. You can also add an app yourself in **Settings**, with other names that you say for it.
- **Closes apps.** It asks before that, because work that is not saved can be lost. Only your own spoken words, such as "close Safari", need no question. It never forces an app to end.
- **Asks before risky presses.** A yes or no window appears before it presses a button that looks like sending, paying, deleting, publishing, replacing or resetting. If you say the whole name yourself, such as "click Send", it sends or publishes without that question. Paying, deleting and replacing still ask.
- **Talks and listens.** Voice can run on your Mac or through Google's Gemini Live. You can also just type.
- **Shows what AI models cost.** You can see today and this month, and set a limit.

## What works, and what doesn't

"Tried" means that a person did it by voice on a real Mac. "Simulated" means that it passed our automatic tests with made-up apps, and real apps can behave differently.

| What you want | State |
|---|---|
| Open and close apps, sums in Calculator | Tried, works |
| Go to a web address in Safari | Tried, works |
| Choose your account on Google's sign-in page, press Continue | Tried, works |
| Scroll, open folders and press buttons in Gmail | Tried, works |
| Open the first or second email in Gmail | Tried, works since the second try |
| Write and send an email in Gmail, in Safari | Tried, works since the second try. The first mail went out without its message. A spoken address can be heard wrong, so check it before you send |
| Write an email in Gmail in Chrome, or in another mail app | Not tried |
| Everyday phrases without exact names, such as "cheapest first" | Simulated: 29 of 38 right |
| Longer tasks with several steps | Simulated, except in Calculator and TextEdit |
| Change one part of a long text | Weak. Check the result |
| Icons that have no name | Only by number: say "show numbers", then "click 12" |
| Games, drawings, video, remote desktops | No. They give Blood Drive no names to work with |
| Right click, double click, drag | No |
| Any language other than English | No |
| Windows, Linux, Intel Macs | No |

It also makes mistakes. In our tries it once heard "open Safari" as "opens safari" and pressed a wrong button in another app, and once it opened a web page in Chrome instead of Safari. Both have a fix now, which was not tried by hand yet. So stay near the stop keys, Control+Option+Escape.

## How it works, and why we built it this way

Blood Drive never looks at a picture of your screen. macOS keeps a list of the buttons, links and fields in each window for people who use a screen reader, and Blood Drive reads that list.

We wanted it to run on a Mac without a paid service, so the work goes to the cheapest part that can do it:

1. **Speech becomes text on your Mac.** You can choose Google's Gemini instead.
2. **Plain rules handle everyday commands.** "Go to gmail.com", "scroll down" and "click Send" need no AI model. Of 177 common commands that we collected, 165 work this way.
3. **A small model picks the rest.** For "select my account" or "cheapest first", the free model Gemma gets the names in the window and picks one. If two things fit, you see numbers.
4. **Longer tasks go step by step.** The model chooses a step, Blood Drive does it, reads the window again, and goes on.
5. **Risky steps ask you.** That check is plain code. No model can turn it off.

**What we gave up for that:** Blood Drive is blind to anything without a name. A larger model in a data center understands more, and a model that sees the screen can find an icon. You can choose Claude for typed requests, but it also reads only the names.

**We tested a model that sees.** We gave a free [vision model](https://huggingface.co/exla-ai/offstage-macos-agent-9b-mlx-8bit) pictures of the same windows. It is not part of Blood Drive today.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/right-dark.svg">
  <img alt="How often each way found the right thing. 38 everyday phrases: Gemma with the names 76 percent, the vision model 87 percent. 27 icons without a name: Gemma can't see them, the vision model 96 percent." src="docs/images/right-light.svg">
</picture>

It found more, but it also clicked in 3 cases where nothing should be clicked. One of them was "honey, dinner is ready". Gemma did that 0 times. That is why the names come first.

### How fast it is

These are two real tries by voice, on a Mac Studio with an M5 Max. Most of these commands need no AI model.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/try-dark.svg">
  <img alt="Seconds from the end of a sentence to the click, on an M5 Max. Scroll 0.03, choose an account 0.09, open a folder in Gmail 0.2, open an email 0.4, open Safari 0.7, open gmail.com 1.2, press Continue with Gemma 1.2." src="docs/images/try-light.svg">
</picture>

When Gemma has to pick, your Mac matters more:

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/macs-dark.svg">
  <img alt="Seconds for Gemma to pick one thing. Typical: 0.4 on an M5 Max, 0.7 on an M2 Pro. One in ten is slower than 0.7 on the M5 Max and 1.5 on the M2 Pro." src="docs/images/macs-light.svg">
</picture>

- **Both Macs were equally right:** the model alone picked an accepted step in 28 to 30 of 38 requests.
- **The first request takes longer,** because the model has to load. That took 1.5 to 13 seconds in our tests, and has been 22 seconds once.
- **Longer tasks take many steps,** so they take many seconds. We have no fair number for them yet.
- **Slower Macs, and Macs with less than 32 GB, are not tested.**

The vision model needed about 1.4 seconds for each look at the screen, on the M5 Max.

Read all of this with care. These are two Macs, few tries and mostly made-up windows. The same requests give a slightly different result in each run, so a difference of one or two means nothing. All numbers, the method and what they leave out are in [docs/benchmarks.md](docs/benchmarks.md#everyday-phrases-and-a-model-that-sees). To time your own Mac, get the code and run `python3 tools/speed-test.py`. It sends nothing off your Mac.

## Requirements

- An Apple silicon Mac. Intel Macs, Windows and Linux are not supported.
- macOS 15 or later. It has been tested only on macOS 27.2 and 27.3.1, on one Mac each.
- For plain English requests, local voice and text mode: [Ollama](https://ollama.com), and enough memory for a 9.5 GB AI model. Blood Drive has not been tested on a Mac with less than 32 GB.
- To build it from source, you need more. See [Build it from source](#build-it-from-source).

## Install

1. Download `Blood-Drive-0.6.0.dmg` from the [newest release](https://github.com/Mariano215/blood-drive/releases/latest). It is about 8 MB.
2. Open it, drag **Blood Drive** to **Applications**, and open it from there. Apple has checked the app for malicious software. macOS can still ask if you want to open an app from the internet.
3. A window shows how to give Blood Drive its permission, and opens the right page. Only you can give it. More is [below](#give-the-permission).
4. For plain English requests and local voice, install Ollama, open it once, and get the AI model (about 9.5 GB):

   ```sh
   ollama pull gemma4:e4b-mlx
   ```

A small window opens with **Start Talking** and **Settings**, and an icon appears in the menu bar. The part that presses buttons runs in the background and has no icon.

**What was tested,** each once:

- On one Mac with macOS 27.2, version 0.2.1 of the download noticed its new permission by itself, and then pressed buttons in Calculator by voice.
- On another Mac with macOS 27.3.1, the unpublished version 0.2.0 pressed buttons in Calculator by voice, but only after a restart of Blood Drive by hand. An update to 0.2.1 with **Update Now** then kept the permissions, and Calculator worked by voice right after.
- On the first Mac, now with macOS 27.3.1, test copies of 0.4.0 opened Comfy Desktop and DaVinci Resolve, closed both of them, Xcode and Calculator after a question, and worked out 20 percent of 5400 in Calculator, all by voice.
- On the same Mac, the signed 0.4.0 was installed over 0.3.0 by hand. Then **Connect…** added it to the Claude app, and Claude worked out 6 times 7 in Calculator.
- On the other Mac, **Update Now** updated 0.3.1 to 0.4.0. After it, Calculator closed by voice.
- On the first Mac, a test copy of 0.5.0 opened Calculator, worked out 47 times 6 and closed it after a question, all by voice with the talk shortcut. With `codex -a on-request`, Codex worked out 38 times 7 in Calculator through it.
- On the same Mac, the signed 0.5.0 was installed. With the talk shortcut, it opened Calculator, worked out 36 times 4 and closed it after a question, which was answered with the mouse.
- On a MacBook Pro, **Update Now** updated 0.4.0 to 0.5.0.
- Test copies of 0.6.0 were used by voice in Safari and Gmail on two Macs, a Mac Studio and a MacBook Pro. What worked is in [What works, and what doesn't](#what-works-and-what-doesnt).

**Not tested yet:** the signed 0.6.0, **Update Now** from 0.5.0 to 0.6.0, **Connect…** for Claude Code in **Settings > Assistants**, an answer by keyboard to a question in the app, Codex with any app other than Calculator, Grok Build with real work in an app, a first install of the download on macOS 27.3.1, a Mac that never had Blood Drive, macOS 15 to 27.1, and the start after a restart of the Mac.

### If you have version 0.1

Version 0.1 was built on your Mac by `install.sh`. It can only open the release page, so you make this move by hand, once:

1. Download and open the new app, as above.
2. Its window says that the Blood Drive you built yourself is still there. Click **Replace…**, and then **Replace**. This removes the old programs from `/Applications/Blood Drive`. Your settings, records and API keys stay. If you click **Keep Both** first, you can still replace it later in **Settings**.
3. In System Settings, remove the old **Blood Drive** entry with **−**, then give the new app its permission. macOS also asks for the microphone again.

macOS asks again because the new app has another signature. All later versions will have the same one, so this should be the last time. If you saved an API key, macOS can ask once if the new app may use it.

This move worked once, on one Mac with macOS 27.2. To be safe, copy the folder `/Applications/Blood Drive` first. The old folder goes away too, if nothing of yours is in it. Version 0.2.1 could leave it almost empty. You can move such a folder to the Trash.

### Give the permission

In **System Settings > Privacy & Security**, the page depends on your macOS:

| macOS | Page |
|---|---|
| 27.3 or later | **System & App Protection Override** |
| 27.0 to 27.2 | **Device Control and Data Access** |
| 26 or earlier | **Accessibility** |

**On 27.3 or later,** click **+**, choose `/Applications/Blood Drive.app`, and pick one of two choices:

- **Bypass System Protections**, then **Allow System & App Protection Override:** Blood Drive can use any app on your Mac, now and later. This was tested on macOS 27.3.1 with a version built from source. Apple warns that an app with this choice can control your whole Mac, see every window and read what you type. Use it only if you trust this code.
- **Choose Apps:** Blood Drive can use only the apps you add. Set each one to **Ask First** or **At Any Time**. To add an app later, click the **i** button next to Blood Drive. **Not tested yet:** Blood Drive with this choice.

Apple explains both in [this article](https://support.apple.com/en-us/149699).

**On 27.2 or earlier,** turn on **Blood Drive**. If it isn't in the list, click **+** and choose `/Applications/Blood Drive.app`.

If you built it from source, the app is `/Applications/Blood Drive/Blood Drive.app`.

If an older Blood Drive is in the list, remove it with **−** first, then add the new one.

**With the download, you don't have to restart anything.** While the permission is missing, Blood Drive looks for it every few seconds. When it is there, the part that presses buttons starts again by itself, but never in the middle of an action. If nothing happens within a minute, click **Restart Blood Drive** in the window. With a source build, the installer restarts it for you before the Calculator test.

On macOS 27.3 or later, macOS only says that Blood Drive may use at least one app, not which. If it refuses an app, the window comes back and names that app.

With any of these choices, Blood Drive itself asks before it uses an app for the first time, unless you name the app when you speak, or it is in front. At the first start, one window asks about everyday apps such as Calculator, Notes and Calendar together. Browsers, mail and chat apps in it are not marked. **Ask for Each App** allows none of them, and you can change the list later in **Settings > Safety and Privacy**. By default, it leaves password managers, banking apps it knows, terminals and System Settings alone. You can allow one of these for yourself in **Settings > Safety and Privacy**, after a warning. AI assistants and cloud models can never use them.

### Update or remove it

To update, click **Update Now** when the app shows a new version. See [Updates](#updates).

To remove Blood Drive:

1. Choose **Quit Blood Drive** in the menu bar. It ends all parts of the app. If a task still runs, it asks first.
2. Move `/Applications/Blood Drive.app` to the Trash, and remove its entries in System Settings. If you had version 0.1, also delete `~/Library/LaunchAgents/local.blood-drive.start.plist`, which opens Blood Drive at login. If you set up the command, also delete the link `~/.local/bin/blood-drive`, and the lines from `# >>> Blood Drive >>>` to `# <<< Blood Drive <<<` in `~/.zshrc`.
3. Your settings and records are in `~/Library/Application Support/Blood Drive`. Delete that folder too if you don't want to keep them. API keys are in your Keychain, under names that begin with `blood-drive`.

### What the permission means

With it, Blood Drive can read and press controls in your other apps, through macOS's Accessibility features. Any program running under your Mac account can send requests to Blood Drive while it is running, so quit it when you don't need it:

```sh
blood-drive quit
```

**Quit Blood Drive** in the menu bar does that too, and also ends the voice app. A program that you connected, such as Claude Code, starts the background part again when it needs it, without the voice app and the microphone. Quitting does not turn off a start at login.

## Try it

With the download, open **Settings** in Blood Drive first, and click **Set Up…** next to **Command in Terminal**. It says what it will change before it does anything: a link in `~/.local/bin`, and a line in `~/.zshrc` if Terminal doesn't know that folder yet. Then open a new Terminal window. A source build has already done that.

Now run these two lines. The first opens Calculator, and the second presses its buttons:

```sh
blood-drive open Calculator
blood-drive "$(pgrep -x Calculator)" press 5 Multiply 8 Equals
```

If you have not allowed Calculator yet, Blood Drive asks if it may use it. Click Yes. Calculator should then show 40. If macOS refuses instead, the message names the app and the page in System Settings to open.

If it says "The process ID must be a positive number", Calculator is not open.

| Command | What it does |
|---|---|
| `blood-drive PID` | Lists the controls in an app's window |
| `blood-drive PID press NAME...` | Presses one or more buttons, in order |
| `blood-drive ask "REQUEST"` | Follows a request in plain English, with a local AI model by default |
| `blood-drive stop` | Stops everything running or waiting |
| `blood-drive usage` | Shows what AI models have cost |
| `blood-drive report actions 20` | Shows the last 20 things it did |
| `blood-drive quit` | Closes Blood Drive |

For `ask`, you need Ollama and the AI model. Clear Calculator first, because digits that are still there could be joined with the new ones. Now try:

```sh
blood-drive ask "What is 12 times 9? Use Calculator"
```

It lists each step, including the buttons it presses, and should end with 108. The first request takes longer, while the AI model loads.

Requests have worked in real tests in Calculator and TextEdit. More is in [docs/brain.md](docs/brain.md).

You can choose Claude for typed requests instead, with your own Anthropic API key. Then your request, the text in the window and the names in the menus go to Anthropic at each step, and Anthropic charges for it. Blood Drive asks you once before that. Claude then has the same limits as an [assistant](docs/assistants.md): it needs its own Yes for each app, and it can't use password managers, terminals and the other blocked apps, also if you allowed them. Voice can't use Claude yet. The setup is in [docs/brain.md](docs/brain.md#claude).

The pages in `docs` write the command as `build/blood-drive`, which is the copy in the folder where you built it.

### Let Claude, Codex or Grok Build use your apps

Claude Code, the Claude app, Codex and Grok Build can use Blood Drive as a tool. They get a window as text and press buttons by name. Choose **Settings > Assistants**, then **Connect…**. Or type one of these:

```sh
blood-drive connect claude-code
blood-drive connect claude-app
blood-drive connect codex
blood-drive connect grok-build
```

**The text in the windows that the assistant reads then leaves your Mac.** With Claude it goes to Anthropic, and with Codex to OpenAI. With Grok Build it goes to the company behind it and to the maker of the AI model that you choose there. Blood Drive asks you about each app again for each assistant, and before risky actions. What they can and can't do is in [docs/assistants.md](docs/assistants.md).

To connect your own program, see [docs/protocol.md](docs/protocol.md).

## Voice

By voice, it opens and closes apps, goes to web addresses, clicks what you name, shows numbers to click, scrolls, types, and does longer tasks. What was tried on a real Mac is [above](#what-works-and-what-doesnt). If it is not sure what it heard, it asks, for example "Do you want me to open or close Comfy Desktop?". To close an app, "close" works better than "quit", which it often hears as another word.

| Mode | Where it runs | Cost |
|---|---|---|
| `local` | Speech, the AI model and the voice all run on your Mac | No usage fee |
| `gemini` | Your audio goes to Google's Gemini Live | $0.09 for each connected minute, including silence, plus thinking tokens (checked December 29, 2026) |
| `text` | You type, and a local model answers | No usage fee |

### Set up local voice

This needs Ollama and the AI model too. Open **Blood Drive**, and click **Start Talking**.

With a source build, open both apps. If you left the voice app out, run `./install.sh --voice` first:

```sh
open -g "/Applications/Blood Drive/Blood Drive.app"
open "/Applications/Blood Drive/Blood Drive Voice.app"
```

Allow the microphone when macOS asks. The first run downloads about 470 MB of speech models. After that, local voice also works with the network off. That was tested on one Mac.

If you can't see the icon in the menu bar, open the app again to get back to the window.

**Closing the window does not end a talk, and the microphone stays on.** To end it, press Control+Option+Escape, use the icon in the menu bar, or open the app again and click **Stop Talking**.

You can also press Control+Option+B in any app, once to start and once to stop. Or hold it while you talk, and let go: the microphone goes off, and the talk ends after the answer. It needs no other permission. You can change these keys or turn them off in **Settings**.

The microphone is on only between **Start Talking** and **Stop Talking**. A heartbeat sound tells you when it starts to listen, and another when the microphone goes off. The first start takes longer, while the AI model loads.

Fang, the small mascot, shows where Blood Drive presses. To turn it off, open **Settings** and turn off **Show Fang**.

Say "calculator" in your request. It ignores button presses you didn't clearly ask for.

### Set up Gemini voice

You need your own Gemini API key. Save it in your Mac's Keychain. This command asks for the key, so it doesn't end up in your Terminal history:

```sh
security add-generic-password -s blood-drive-gemini -a "$USER" -w
```

Then open **Settings** and set **Talk with** to **Gemini voice**.

A session closes after one minute without talking, or after 10 minutes. **Not tested yet:** that limit with the real Gemini service.

### Choose your model and voice

Both are in **Settings**. You can also change them in Terminal. This is the program in the download. In a source build, it is `.build/release/BloodVoice` in the `voice` folder:

```sh
voice="/Applications/Blood Drive.app/Contents/Helpers/Blood Drive Voice.app/Contents/MacOS/BloodVoice"
"$voice" models          # AI models you have in Ollama
"$voice" voices          # local voices
"$voice" set llm NAME
"$voice" set voice NAME
```

### Speed

In two tests with recorded questions, local voice began answering in 0.83 and 0.73 seconds, and went quiet about 0.15 seconds after an interruption. Those are medians of 6 runs each on an M5 Max with 128 GB of memory. They leave out the delay of a real microphone and speaker, and the start before the first question. How long commands take is [above](#how-fast-it-is).

## Build it from source

You don't need this if you use the download. The installer builds Blood Drive on your Mac. It has worked on two Macs, with macOS 27.2 and 27.3.1, where Blood was already installed. **Not tested yet on a real Mac:** its download of Blood, the start at login, and going back to the old version when an update fails.

You need Xcode Command Line Tools and Blood 0.0.26, which the installer can get for you. For voice, you need full Xcode: open it once and accept its license first.

1. Get the code and see what is missing. This changes nothing on your Mac:

   ```sh
   git clone https://github.com/Mariano215/blood-drive.git
   cd blood-drive
   ./install.sh --check
   ```

2. Install it:

   ```sh
   ./install.sh
   ```

   It asks before each download: Blood (about 140 MB), source packages for the voice app (about 480 MB) and the AI model (about 9.5 GB). It never uses `sudo`.

3. While the installer waits, give Blood Drive its permission, as described [above](#give-the-permission). Then answer `y` to the Calculator test, which also restarts Blood Drive, and click Yes when Blood Drive asks about Calculator.

4. Open a new Terminal window, so that it knows the `blood-drive` command.

A source build has two apps in `/Applications/Blood Drive`: **Blood Drive**, which has no icon, and **Blood Drive Voice**. Use one kind of installation, not both.

### Let a coding assistant build it

Get the code, open an assistant that can run commands, such as Claude Code or Codex, in its folder, and paste this:

> Install Blood Drive from this folder. Read `docs/install-with-an-assistant.md` and `install.sh` before you run anything, and follow the rules in that document. Start with `./install.sh --check` and tell me what is missing. Ask me before each download. I give the permissions myself.

### What the installer changes

- It puts the apps and the command in `/Applications/Blood Drive`.
- It adds a link in `~/.local/bin`, and a marked block in `~/.zshrc` if your Terminal needs it to find the command. If you use bash, that is `~/.bash_profile`.
- Only if you say yes, it adds Blood in `~/.blood`, the AI model in Ollama, and a start at login in `~/Library/LaunchAgents`.

Keep the folder you downloaded if you use a local voice that isn't English, because the voice app reads files from it.

### Update or remove a source build

To update, get the new code with `git pull`, or download it again, and run `./install.sh` again. If the new version doesn't start, the installer puts the old one back.

macOS may want the permission again after an update, because each build has a new signature. Remove the old entry and add the app again. If you have your own signing certificate, set `SIGN_IDENTITY` to it when you run the installer. That can avoid it.

To remove it, run `./install.sh --uninstall`. Your settings, records and API keys stay, and it tells you where they are.

## Safety checks

Blood Drive checks every button name in a request before it presses the first one. If a name looks risky, it asks you.

- **It asks about new apps.** It asks before it uses an app for the first time, unless you name the app when you speak, or it is in front. It leaves System Settings alone by default.
- **You answer with the mouse or the keyboard.** Click Yes or No. Or press Control+Option+A to bring the question to the front, then Tab to move and Return to answer. Escape is No. Keys that another program sends don't count. There is no countdown, and nothing is pressed until you answer.
- **The AI can't answer for you.** No AI model or assistant can press Yes. You can answer questions about your own requests by voice: hold the talk key and say yes or no.
- **It can miss things.** It reads English names only. It can miss a button with no name, or an OK button that deletes something.

Treat it as a help, not a guarantee. Details are in [docs/safety.md](docs/safety.md).

## Cost meter

```sh
blood-drive usage                # today and this month
blood-drive usage limit day 5    # stop cloud models at $5 a day
```

The default limit for cloud models is $2 a day, with a warning at 80%. A call already running can go slightly over. Every amount is an estimate, and your provider's bill is the final word.

The limit only covers programs that report to the meter. Gemini voice and typed requests with Claude do, and they only start while Blood Drive is running.

## Updates

Once a day, the voice app asks GitHub if there is a new version, but not during a talk. It downloads nothing until you click.

- **With the download,** click **Update Now**. The app gets the new version, checks its signature, replaces itself and opens again. If the new version doesn't start within 90 seconds, the old one comes back.
- **With a source build,** the button opens the release page.

The one-click update of the real download worked from 0.2.0 to 0.2.1, from 0.3.0 to 0.3.1 and from 0.3.1 to 0.4.0, on macOS 27.3.1, and from 0.4.0 to 0.5.0 on a MacBook Pro. The first one kept the permissions, and Calculator worked by voice right after. **Not tested yet:** going back to the old version outside of the automatic tests.

The check sends nothing about how you use Blood Drive. GitHub sees your internet address, as with any visit. To turn it off, open **Settings > Updates** and turn off **Check for updates once a day**.

## What it saves on your Mac

| What | Where | How to remove it |
|---|---|---|
| Usage records: time, model and cost. Never what you said, typed or had on screen | Blood Drive | `blood-drive usage delete` for the background app. Voice keeps its own file, which goes when you set `keep-records` to `off` |
| Action log: the app, the names of buttons and menu items, and your answers. Never what you typed. A button's name can still hold private words, such as a person's name | Blood Drive | Set `keep-records` to `off` |
| Recent prompts, which can include what you typed or said and text from windows | Ollama, a separate program | See below |

Blood Drive deletes its own details after 30 days unless you change `keep-records` with the voice program: `"$voice" set keep-records off`, with `$voice` as in [Choose your model and voice](#choose-your-model-and-voice). Voice clears its file only while it runs. More is in [docs/usage.md](docs/usage.md).

Ollama keeps its prompt cache for 24 hours after the last use by default, up to 10% of the disk. To turn it off, start Ollama with `OLLAMA_KV_CACHE_DISK_SIZE=0`. See the [Ollama FAQ](https://github.com/ollama/ollama/blob/main/docs/faq.mdx).

## Known limits

The most important ones are in [What works, and what doesn't](#what-works-and-what-doesnt). There are more:

- It can't add to a text that has several lines. It can only replace the whole text, and only if you say so, as in "replace the note with milk".
- The local speech recognition can also mishear the names of apps.
- With a Bluetooth or AirPlay speaker, it doesn't listen while it talks, so you interrupt it with a keyboard shortcut.
- Plain English requests that search inside an app have been tested only on simulated apps.
- iPhone apps on the Mac are new here. Only one has been tested.
- It can be fooled by text on the screen. In practice runs on simulated apps, the small local model twice followed a hidden instruction and tried to move a file to the Trash. The safety question stopped it both times, so read the question before you answer Yes.
- Answers by keyboard were tested only on macOS 27.3.1. VoiceOver is not tested.
- The screen must be unlocked.
- Button names must match exactly, and they change with your Mac's language.
- Blood is changing fast, and an update to it may break a build from source.

## Report a problem

Open an issue with the app you tried, the button name, your macOS version and the error message. Leave out anything private, because issues are public.

## License

Blood Drive is released under the [MIT License](LICENSE).

The download has the license texts of everything in it: `Contents/Resources/Licenses.txt` in the app. Updates use [Sparkle](https://sparkle-project.org), under the MIT License.

Voice uses parts made by others, under their own licenses:

- [speech-swift](https://github.com/soniqo/speech-swift), Apache 2.0
- Silero VAD, MIT
- Smart Turn, BSD 2-Clause
- Kokoro, Apache 2.0
- Pocket TTS by Kyutai, with a voice by Alba MacKenna, converted by FluidInference, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)
- Parakeet EOU by NVIDIA, NVIDIA Open Model License

The name in the images is set in Bagel Fat One, under the SIL Open Font License.

Blood Drive is not connected with Anomaly, the makers of Blood, or with any blood donation service.

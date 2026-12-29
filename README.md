![Blood Drive. Fang, a red drop with fangs and bat wings.](design/brand/readme-header.png)

# Blood Drive

Blood Drive is a free Mac app that presses buttons in other apps by name. Your pointer stays where you left it.

You can talk to it, and it talks back. Interrupt it whenever you like.

> **Early software.** So far it has been tested on two Macs, mostly in Calculator. It is written in [Blood](https://github.com/anomalyco/blood), a language labeled early pre-alpha. Expect things to break, and don't use it for anything you can't undo.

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
- **Asks first.** It asks before it uses an app for the first time.
- **Asks before risky presses.** A yes or no window appears before it presses a button that looks like sending, paying, deleting or publishing.
- **Talks and listens.** Voice can run on your Mac or through Google's Gemini Live. You can also just type.
- **Shows what AI models cost.** You can see today and this month, and set a limit.

## Requirements

- An Apple silicon Mac. Intel Macs, Windows and Linux are not supported.
- macOS 27.2 or 27.3.1, the only versions it has been tested on. The Blood language supports macOS 15 or later, so older versions may work, but voice may not start on them.
- To build it: Xcode Command Line Tools, and Blood 0.0.26, which the installer can get for you.
- For the local AI model: enough memory for a 9.5 GB model. Blood Drive has not been tested on a Mac with less than 32 GB.
- For voice: full Xcode. Open it once and accept its license first. Local voice, text mode and plain English requests also need [Ollama](https://ollama.com).

## Install

There is no ready-made download yet, so the installer builds Blood Drive on your Mac. It has worked on two Macs, with macOS 27.2 and 27.3.1, where Blood was already installed. **Not tested yet on a real Mac:** its download of Blood, the start at login, and going back to the old version when an update fails.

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

   It asks before each download: Blood (about 140 MB), source packages for the voice app (about 480 MB) and the AI model (about 9.5 GB). It never uses `sudo`. For voice, get full Xcode first. For voice or plain English requests, get [Ollama](https://ollama.com) first and open it once.

3. While the installer waits, give Blood Drive its permission, as described below. Only you can do this. Then answer `y` to the Calculator test, and click Yes when Blood Drive asks about Calculator.

4. Open a new Terminal window, so that it knows the `blood-drive` command.

**Blood Drive has no icon of its own.** It works in the background and starts by itself when a command needs it. The icon in the menu bar comes with the [voice app](#voice).

### Let a coding assistant install it

Download this repository, open an assistant that can run commands, such as Claude Code or Codex, in its folder, and paste this:

> Install Blood Drive from this folder. Read `docs/install-with-an-assistant.md` and `install.sh` before you run anything, and follow the rules in that document. Start with `./install.sh --check` and tell me what is missing. Ask me before each download. I give the permissions myself.

### Give the permission

In **System Settings > Privacy & Security**, the page depends on your macOS:

| macOS | Page |
|---|---|
| 27.3 or later | **System & App Protection Override** |
| 27.0 to 27.2 | **Device Control and Data Access** |
| 26 or earlier | **Accessibility** |

**On 27.3 or later,** click **+**, choose `/Applications/Blood Drive/Blood Drive.app`, and pick one of two choices:

- **Bypass System Protections**, then **Allow System & App Protection Override:** Blood Drive can use any app on your Mac, now and later. This was tested on macOS 27.3.1. Apple warns that an app with this choice can control your whole Mac, see every window and read what you type. Use it only if you trust this code.
- **Choose Apps:** Blood Drive can use only the apps you add. Set each one to **Ask First** or **At Any Time**. To add an app later, click the **i** button next to Blood Drive. **Not tested yet:** Blood Drive with this choice.

Apple explains both in [this article](https://support.apple.com/en-us/149699).

**On 27.2 or earlier,** turn on **Blood Drive**. If it isn't in the list, click **+** and choose `/Applications/Blood Drive/Blood Drive.app`.

If an older Blood Drive is in the list, remove it with **−** first, then add the new one.

**After you give the permission, Blood Drive must restart,** because it can miss a permission that it gets while it runs. The installer's Calculator test does that for you. If you skip the test, or give the permission later, run:

```sh
blood-drive quit; sleep 1
open -g "/Applications/Blood Drive/Blood Drive.app"
```

With any of these choices, Blood Drive itself asks before it uses an app for the first time. By default, it leaves password managers, banking apps it knows, terminals and System Settings alone.

### What the installer changes

- It puts the apps and the command in `/Applications/Blood Drive`.
- It adds a link in `~/.local/bin`, and a marked block in `~/.zshrc` if your Terminal needs it to find the command. If you use bash, that is `~/.bash_profile`.
- Only if you say yes, it adds Blood in `~/.blood`, the AI model in Ollama, and a start at login in `~/Library/LaunchAgents`.

Keep the folder you downloaded if you use a local voice that isn't English, because the voice app reads files from it.

### Update or remove it

To update, get the new code with `git pull`, or download it again, and run `./install.sh` again. If the new version doesn't start, the installer puts the old one back.

macOS may want the permission again after an update, because each build has a new signature. Remove the old entry and add the app again. If you have your own signing certificate, set `SIGN_IDENTITY` to it when you run the installer. That can avoid it.

To remove Blood Drive, run `./install.sh --uninstall`. Your settings, records and API keys stay, and it tells you where they are.

### What the permission means

With it, Blood Drive can read and press controls in your other apps, through macOS's Accessibility features. Any program running under your Mac account can send requests to Blood Drive while it is running, so quit it when you don't need it:

```sh
blood-drive quit
```

## Try it

Run these two lines in Terminal. The first opens Calculator, and the second presses its buttons:

```sh
blood-drive open Calculator
blood-drive "$(pgrep -x Calculator)" press 5 Multiply 8 Equals
```

The first time, Blood Drive asks if it may use Calculator. Click Yes. Calculator should then show 40. If macOS refuses instead, the message names the app and the page in System Settings to open.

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

For `ask`, you need Ollama and the AI model. If you skipped them, open Ollama once, then run `ollama pull gemma4:e4b-mlx`. Clear Calculator first, because digits that are still there could be joined with the new ones. Now try:

```sh
blood-drive ask "What is 12 times 9? Use Calculator"
```

It lists each step, including the buttons it presses, and should end with 108. The first request takes longer, while the AI model loads.

Requests have worked in real tests in Calculator and TextEdit. More is in [docs/brain.md](docs/brain.md).

You can choose Claude for typed requests instead, with your own Anthropic API key. Then your request, the text in the window and the names in the menus go to Anthropic at each step, and Anthropic charges for it. Blood Drive asks you once before that. Voice can't use Claude yet. The setup is in [docs/brain.md](docs/brain.md#claude).

The pages in `docs` write the command as `build/blood-drive`, which is the copy in the folder where you built it.

### Let Claude use your apps

Claude Code and the Claude app can use Blood Drive as a tool. They get a window as text and press buttons by name:

```sh
blood-drive connect claude-code
blood-drive connect claude-app
```

**The text in the windows that Claude reads then goes to Anthropic.** Blood Drive asks you about each app again for Claude, and before risky actions. What it can and can't do is in [docs/assistants.md](docs/assistants.md).

To connect your own program, see [docs/protocol.md](docs/protocol.md).

## Voice

Voice is a prototype in the `voice` folder. **By voice, it can open apps, but it can only press buttons in Calculator for now.**

| Mode | Where it runs | Cost |
|---|---|---|
| `local` | Speech, the AI model and the voice all run on your Mac | No usage fee |
| `gemini` | Your audio goes to Google's Gemini Live | $0.09 for each connected minute, including silence, plus thinking tokens (checked December 29, 2026) |
| `text` | You type, and a local model answers | No usage fee |

### Set up local voice

This needs Ollama and the AI model too. If you left the voice app out, run `./install.sh --voice`. Then open Blood Drive, so that voice can press buttons, and the voice app:

```sh
open -g "/Applications/Blood Drive/Blood Drive.app"
open "/Applications/Blood Drive/Blood Drive Voice.app"
```

Allow the microphone when macOS asks. The first run downloads about 470 MB of speech models. After that, local voice also works with the network off. That was tested on one Mac.

A small window opens with **Start Talking** and **Settings**. The app also has an icon in the menu bar. If you can't see the icon, open the app again to get back to the window.

**Closing the window does not end a talk, and the microphone stays on.** To end it, press Control+Option+Escape, use the icon in the menu bar, or open the app again and click **Stop Talking**.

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

Both are in **Settings**. You can also change them in Terminal, in the `voice` folder:

```sh
.build/release/BloodVoice models          # AI models you have in Ollama
.build/release/BloodVoice voices          # local voices
.build/release/BloodVoice set llm NAME
.build/release/BloodVoice set voice NAME
```

### Speed

In two tests with recorded questions, local voice began answering in 0.83 and 0.73 seconds, and went quiet about 0.15 seconds after an interruption. Those are medians of 6 runs each on an M5 Max with 128 GB of memory. They leave out the delay of a real microphone and speaker, and the start before the first question. Slower Macs will take longer.

## Safety checks

Blood Drive checks every button name in a request before it presses the first one. If a name looks risky, it asks you.

- **It asks about new apps.** It asks before it uses an app for the first time, and it leaves System Settings alone by default.
- **You answer with the mouse.** Click Yes or No. There is no countdown, and nothing is pressed until you answer.
- **The AI can't answer for you.** No request can press Yes. You can't answer by voice yet either.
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

Once a day, the voice app asks GitHub if there is a new version, but not during a talk. If there is one, it shows you a button that opens the release page. It never downloads or installs an update.

The check sends nothing about how you use Blood Drive. GitHub sees your internet address, as with any visit. To turn it off, open **Settings > Updates** and turn off **Check for updates once a day**, or run `.build/release/BloodVoice set check-updates off` in the `voice` folder.

## What it saves on your Mac

| What | Where | How to remove it |
|---|---|---|
| Usage records: time, model and cost. Never what you said, typed or had on screen | Blood Drive | `blood-drive usage delete` for the background app. Voice keeps its own file, which goes when you set `keep-records` to `off` |
| Action log: the app, the names of buttons and menu items, and your answers. Never what you typed. A button's name can still hold private words, such as a person's name | Blood Drive | Set `keep-records` to `off` |
| Recent prompts, which can include what you typed or said and text from windows | Ollama, a separate program | See below |

Blood Drive deletes its own details after 30 days unless you change `keep-records`, for example with `.build/release/BloodVoice set keep-records off` in the `voice` folder. Voice clears its file only while it runs. More is in [docs/usage.md](docs/usage.md).

Ollama keeps its prompt cache for 24 hours after the last use by default, up to 10% of the disk. To turn it off, start Ollama with `OLLAMA_KV_CACHE_DISK_SIZE=0`. See the [Ollama FAQ](https://github.com/ollama/ollama/blob/main/docs/faq.mdx).

## Known limits

- Mac only.
- Tried in very few real apps. Apps that don't label their buttons may not work.
- By voice, it presses buttons in Calculator only.
- With a Bluetooth or AirPlay speaker, it doesn't listen while it talks, so you interrupt it with a keyboard shortcut.
- Plain English requests that search inside an app have been tested only on simulated apps.
- iPhone apps on the Mac are new here. Only one has been tested.
- It can be fooled by text on the screen. In practice runs on simulated apps, the small local model twice followed a hidden instruction and tried to move a file to the Trash. The safety question stopped it both times, so read the question before you answer Yes.
- The safety question needs a mouse. The keyboard can't answer it until you click the window, and Tab can't reach Yes, so it doesn't work for people who use only a keyboard or VoiceOver. We plan to fix this.
- The screen must be unlocked.
- Button names must match exactly, and they change with your Mac's language.
- Blood is changing fast, and an update to it may break the build.

## Report a problem

Open an issue with the app you tried, the button name, your macOS version and the error message. Leave out anything private, because issues are public.

## License

Blood Drive is released under the [MIT License](LICENSE).

Voice uses parts made by others, under their own licenses:

- [speech-swift](https://github.com/soniqo/speech-swift), Apache 2.0
- Silero VAD, MIT
- Smart Turn, BSD 2-Clause
- Kokoro, Apache 2.0
- Pocket TTS by Kyutai, with a voice by Alba MacKenna, converted by FluidInference, [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)
- Parakeet EOU by NVIDIA, NVIDIA Open Model License

The name in the images is set in Bagel Fat One, under the SIL Open Font License.

Blood Drive is not connected with Anomaly, the makers of Blood, or with any blood donation service.

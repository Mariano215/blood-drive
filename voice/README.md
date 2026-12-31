# Voice for Blood Drive (prototype)

Talk to Blood Drive and interrupt it at any time. There are three modes, with one set of settings.

| Mode | What runs where |
|---|---|
| `local` | Speech to text, the AI model and the voice all run on this Mac. Free, and your voice and requests stay on this Mac. |
| `gemini` | Gemini Live hears and speaks. $0.09 for each connected minute, also in silence, plus thinking tokens. |
| `text` | You type and it types. It uses the same local model. |

## Build

It needs an Apple silicon Mac, Xcode, and Ollama for the local and text modes. It has been tested on macOS 27.2 and 27.3.1 only, and it may not start on older versions.

    export DEVELOPER_DIR=/Applications/Xcode.app
    swift build -c release --build-system native

`--build-system native` avoids a separate Xcode download for GPU shaders that this program does not use.

## Use

    .build/release/BloodVoice                    # talk, Return quits
    .build/release/BloodVoice --mode gemini      # change a setting for one run
    .build/release/BloodVoice set voice am_michael
    .build/release/BloodVoice models             # also: voices, settings, bench 6

| Setting | Values |
|---|---|
| `mode` | `local`, `gemini`, `text` |
| `llm` | Any model in Ollama, for local and text |
| `llm-provider` | `ollama`. Voice stops with a message for any other. |
| `voice` | `alba` starts soonest. `voices` lists 54 others. The window offers the 29 English ones. |
| `speed` | `0.7` to `1.5`, for the local voice. |
| `gemini-model`, `gemini-voice` | `gemini-live-duplex-1`, `Fola` |
| `gemini-interrupt` | `instant`: this Mac cuts the sound. `natural`: Gemini stops by itself, which Google recommends. |
| `actions` | `apps` (the default) does what you ask in any app, through the Blood Drive background app. `practice` does nothing real, and says so. |
| `fang` | `on` or `off`: the small mascot. |
| `mic-sounds` | `on` or `off`: a heartbeat when it starts to listen, and another when the microphone goes off. |
| `stop-shortcut` | Stops the talk from any app. `control+option+escape` at first. |
| `confirm` | `risky` or `every`: when the background app asks before an action. |
| `keep-records` | `off`, `30_days` or `forever`. `off` also deletes the records that are there. |
| `talk-shortcut` | Starts and ends a talk from any app. `control+option+b` at first, or `off`. |

`BloodVoice window` opens the Settings window of the whole app: AI model, voice, speed, text only, and Fang.
`BloodVoice window claude` opens its page for assistants, which runs `blood-drive connect` and shows the notice of that command.

macOS removes the echo of the answer from the microphone, so you can interrupt by voice. A Bluetooth or AirPlay speaker
plays too late for that. With one, Blood Drive doesn't listen while it talks, and the stop shortcut interrupts it.
With headphones it notices in a few seconds that there is no echo, and you can interrupt by voice again.
If an echo comes through on another speaker, it ignores the words that it just said itself, and only other words
interrupt it. If even that fails, it also stops listening while it talks.
`BLOOD_VOICE_ECHO=250 BloodVoice bench 3` tests this without sound, with an echo after 250 ms.
`BloodVoice echo` does it with your real speaker and microphone, for about a minute.

## The app

`SIGN_IDENTITY="YOUR CERTIFICATE" ./app.sh` builds `build/Blood Drive Voice.app`. It shows one icon in the menu bar.
Opening the app, also while it runs, shows a small window with Start Talking and Settings, because the notch can hide the icon.

Once a day, and with Check now in Settings, the app asks GitHub for the number of the newest version. It sends nothing
about how you use it, but GitHub sees your internet address. If there is a newer version, Settings and the small window
say so and can open its web page. An app that you build here never downloads or installs it. The one app that
`package.sh` makes does, after one click. See [docs/release.md](../docs/release.md). `BloodVoice set check-updates off` or the
switch in Settings turns the daily check off. There is no daily check during a talk.
The microphone is on only between Start Talking and Stop Talking, and the icon is then a red microphone.
An hourglass means that it doesn't listen yet, and a heartbeat tells you when it does. The app loads the speech models
when it opens. It downloads them from Hugging Face the first time, and after that it uses the saved files without asking there again. When you open the menu, it loads the AI model and sets up the sound, but the microphone stays off until you click.
If you talk before the AI model is ready, it says so once, and the menu shows it. Ollama keeps the model for 30 minutes after its last use.
The sound follows the Mac's default speaker, also when that changes during a talk. The heartbeats are computed in `Chime.swift`.
The hourglass comes back if the sound stops, such as when a Bluetooth speaker wakes up. The app then starts the microphone
again by itself. If no sound arrives for 10 seconds, it ends the talk and tells you.
The stop shortcut ends the talk, the answer and any action. A talk in a terminal shows the same icon.

The talk shortcut works in every app while the voice app runs. Press it once to start and once to stop. Or hold it while
you talk: when you let go, the microphone goes off, and the talk ends after the answer. If you let go before the heartbeat,
nothing starts. While a safety question about your own request is on the screen, hold the key and say yes or no. The microphone is on only
while you hold it, and hears nothing but the answer. A question of an AI assistant takes only a click or the keyboard. If you
hold the key again within a minute, also over the answer, the conversation goes on. A request that was stopped or refused is
forgotten. A short press, Stop Talking or the stop shortcut ends the conversation. With Gemini you can hold the key too, but each talk is a new conversation, and Google hears only silence after you let go.
So that the key starts a talk quickly, the setup of the microphone and the speaker stays ready while the shortcut is on. The microphone itself is off until you press the key or click.
The shortcut needs no permission. macOS only says that another app has it if that app took it for itself alone.

Reports, in the same window, shows what left this Mac, what each talk cost, and what Blood Drive did. They come from the
background app. `BloodVoice window reports` opens them.

Before the first talk with Gemini, a notice says that the sound goes to Google. Without a yes, nothing starts.

## Fang

Fang is a small mascot, a little larger than the mouse cursor. He shows where Blood Drive acts. He pops up at
the corner of the button, field, menu title or window right as the action happens, with a ring around it, goes on with the next one, and pops away after
the last. While Blood Drive only talks, he sits still under its icon in the menu bar. He shows no text, takes no
clicks or keys, never hides the control, and hides while the safety question is open. With Reduce Motion on, he
appears without any effect.

The background app tells him each place through `watch`, see [the protocol](../docs/protocol.md). Actions never wait
for him. He runs up to about a second behind a fast row of actions, and skips some of a long one.

To turn him off, click the Blood Drive icon in the menu bar, open Settings, or run `BloodVoice set fang off`. It works at once.
He is a separate program, `Fang`, next to `BloodVoice`. The voice goes on without him.
`app.sh` puts him and his art in the app. `FANG_SCREEN=1` lets his
test run on the real screen.

## The settings file

`~/Library/Application Support/Blood Drive/settings.json` is shared by all parts of Blood Drive. It is one flat
JSON object. `BLOOD_DRIVE_DIR` replaces the folder.

- The keys are the settings above with `_` in place of `-`, such as `"gemini_voice"`, and `"fang": true`.
- If the file or a value is missing or not valid, use the default. But never write over a damaged file, because
  the list of blocked apps would be lost, and keep no records then. Another exception is `llm_provider`: stop
  with a message, so a model name never goes to the wrong service.
- `blocked_apps` is a list of bundle identifiers or full paths. The background app acts in none of them.
- To write, keep the keys that you do not know, and rename a new file over the old one, with mode 600.
- To see changes, watch the folder or read the file again. The rename replaces the file.
- No key or password belongs in it.

## Stop

When you start to talk, it cuts the sound and sends `stop` to Blood Drive on a
separate connection. Your first word cancels the answer. Opening an app or pressing a button also needs your own words to ask for it,
because a model once pressed buttons for a question about the tides.

## Open and close apps

"Open Comfy Desktop" or "close Xcode" needs no AI model, so it is quick. Blood Drive always asks on the screen before it closes an app,
because work that is not saved can be lost. A click, the keyboard, or "yes" while you hold the talk key answers a question. Without the key,
a sound or a spoken "yes" leaves it open, and other words end it. An app on the never-touch list is not used, but Settings opens, where you can allow it.

## Everyday commands

"Go to gmail.com", "click Send", "scroll down", "show numbers", "click 12" and "type hello" need no AI model either. See
[brain](../docs/brain.md#without-the-model). If you can see that it worked, there is only a short tap, which `mic-sounds` turns off. It
speaks if something went wrong. "No, in Chrome" corrects the request before it, for a minute.

The numbers are drawn over the window, let clicks through, and go after the next command, after 30 seconds, or when another app comes to
the front.

## Anything else in an app

"Write a note that says buy milk" starts `blood-drive ask --events` with your own words.
It says "On it", and tells you once if a question waits on the screen. Only you can answer that question.
The result is read out as it is, and the model does not get to act on it. A cough does not end a task, but words do,
and so does the stop shortcut. Without the client `blood-drive`, it says that longer tasks are not installed.

## What it ignores

Local mode drops "um" and "uh", and a sound without words only pauses the answer. The model ignores other
filler, uses your last correction, and stays quiet when you talk to somebody else. "Never mind" at the end
stops every action. In Gemini mode, Gemini itself decides what was meant, and any sound cuts the answer
unless `gemini-interrupt` is `natural`.

## The Gemini key

It is read from the login Keychain, service `blood-drive-gemini`. It is never printed or written to a
file. Gemini only starts while the Blood Drive app runs, because the app keeps your daily limit. The
session closes at that limit, if its cost can't be recorded, after a minute in which nobody talks, or
after 10 minutes. Google reports use about every 15 seconds, so a session can go a few cents over.

## Records

Blood Drive's own records never have what you say. But Ollama can save conversations on the disk of this Mac: by default for
24 hours after the last use, and up to 10% of the disk. `keep-records` doesn't change that. To turn it off, start Ollama with
`OLLAMA_KV_CACHE_DISK_SIZE=0`. See the [Ollama FAQ](https://github.com/ollama/ollama/blob/main/docs/faq.mdx).

`~/Library/Application Support/Blood Drive/usage.jsonl` has tokens, seconds and response times. It
never has what was said.

## Speed

See [benchmarks.md](benchmarks.md).

## Third-party parts

[speech-swift](https://github.com/soniqo/speech-swift) (Apache 2.0). Models: Silero VAD (MIT), Smart
Turn (BSD 2-Clause), Kokoro (Apache 2.0), Pocket TTS with the Alba voice (CC BY 4.0, needs credit to
Kyutai, FluidInference and Alba MacKenna), Parakeet
EOU (NVIDIA Open Model License).

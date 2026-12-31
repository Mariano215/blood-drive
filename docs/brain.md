# Plain English requests

```sh
build/blood-drive ask "What is 12 times 9? Use Calculator"
```

The steps go to stderr and the answer to stdout. Exit status: 0 done, 1 not done, 2 wrong arguments
or settings, 70 the app did not start, 130 stopped.

## How it works

1. The model gets the request, the app's menus, the steps so far and the controls in the window.
2. It answers with one action, or with `done` or `fail`.
3. Code checks the action. The background app runs it.
4. The brain reads the window again, tells the model what changed, and repeats, at most 20 times.

If the same step fails or changes nothing twice, the model may only say `done` or `fail`. It may not end the
task before it opened an app. In Calculator, code follows the keys: an operator after another one, or
a number that is not in the request, is not pressed. That needs English key names and numbers in digits.
If the request is a sum, `done` counts only after a number was pressed, because the display can hold an old result.

Text that is in a field gives way only to text that the request holds. So "replace the text with: tea"
works, but "replace the text with a poem" does not yet. An old word in a real search field may go.

If the request is about the whole text and the window shows a document, the text must go into the
document. The model does not see Find, Replace and Select All in the menus, and can't use them.
They stay for a request such as "replace every cat with dog". This knows the difference by English words.

After a request to write or replace text, `done` counts only if the document itself holds the new
text. Text in a Find or Replace field does not. Otherwise the task ends with "could not confirm the
change". This knows such requests by English words, for example "replace", "write" and "put".

Cut, Copy and Paste are refused, and the model does not see them in the menus, unless the request asks
to cut, copy, paste or use the clipboard. A request to copy does not allow Cut. This counts for menu
items and buttons whose name starts with one of these words.

If the request holds the exact new text, code ends the task as soon as the only document in the window
holds just that text, after a write or right after the app was opened. The request may then have no
other wish. Otherwise the model decides. When a word was replaced, the model hears it as a fact.

If an app shows a result late, the brain looks again for up to 0.3 seconds.

## Without the model

Everyday commands need no model. `brain/everyday.blood` reads them, and `brain/quick.blood` does them in the app in front or in the app
that you name:

A loose request, as in "select my account", names nothing on the screen. `brain/guess.blood` then asks the local model once for one step. It gets the
names in the window with numbers, and at most 150 of them. What is in the open message or dialog comes first, and long names are cut. The answer is only a hint: code checks that the number exists, that text for a field or an
address was in the user's own words. With two accounts and no word that says which one, the numbers come and nothing is clicked. A risky control asks, unless
the user said its whole name. A page can at most mislead the model into one click that is not risky.

- "Go to gmail.com", "search for red shoes in Chrome"
- "Click Send", "select the Robin card", "click the second link", "open the File menu"
- "Show numbers", then "click 12". If several things fit, it shows numbers by itself.
- "Scroll down", "go back", "new tab", "press Command S", "type hello"
- "No, in Chrome" after one of these, which corrects it

If a message or a form is open, `brain/mail.blood` fills it in. The window must have such a field now, because the same words can be talk:

- "To robin at example dot com", "subject lunch", "message are you free on Friday", also in one sentence, and "next field"
- "In the first name field enter Ann", for a field of any form
- "Change the number to 215", or the whole address again, which replaces the old one
- "Send it", which says who gets it

After typing, the field is read again, and only what it shows counts as done. If the typing of an address was cut off, the first part is taken out.
Send is not pressed if the To field shows no address, if the window does not show who gets the mail, or another one than the user said, or if the message is empty. "Send it anyway" sends it,
but never with an empty To field.

"Send it" asks no question, because the user named the button. If a model picks Send by itself, the question comes.

It never guesses between two targets. If nothing fits and the sentence is not clearly a command, the model gets it. These rules know
English only. The same safety questions apply.

## The model

The defaults are Ollama on this Mac and `gemma4:e4b-mlx`, the same model as for voice, so that only
one is in memory. Choose another for one run with `--model NAME`, or for good in the app's settings
file, `~/Library/Application Support/Blood Drive/settings.json`:

```json
{"llm":"gemma4:e4b-mlx","llm_provider":"ollama"}
```

- The file is read at the start of each task. Other keys are for other parts of the app.
- If the file is missing or damaged, or `llm` is not a valid name, the default applies.
- `llm_provider` is `ollama` or `anthropic`. Another value stops the task, so that no other model steps in.
- `--provider NAME` and `--steps N` apply to one run.
- Never put an API key in this file.
- Voice reads this file too. It can't use Claude yet, and says so if `llm_provider` is `anthropic`. For now, keep
  `ollama` there if you use voice, and choose Claude with `--provider`.

An Ollama model whose name ends in `cloud` runs in Ollama's cloud. Then the request and the text in
the window leave this Mac. The rules for the notice, the limit and the estimate below apply to it too, with
`ollama_cloud_notice` in the settings. The price list has no such model, so it needs a price in `prices.json`. Blood
Drive knows these models only by their name.

## Claude

Claude works for typed requests (`blood-drive ask`) only so far, not for voice.

```sh
build/blood-drive ask --provider anthropic --model claude-haiku-5-5 "What is 5 times 8? Use Calculator"
```

First add the key to the login Keychain. This asks for it, so it is not in the command:

```sh
security add-generic-password -U -s blood-drive-anthropic -a "$USER" -w
```

macOS then asks whether `blood-drive-claude` may use the key.

There is no default model. Prices in dollars per million tokens, checked on December 29, 2026:

| Model | Input | Output, with thinking |
|---|---|---|
| `claude-haiku-5-5` | 0.10 | 0.50 |
| `claude-sonnet-5-6` | 2 | 10 |
| `claude-opus-5-6` | 4 | 20 |
| `claude-fable-5-2` | 8 | 40 |

- **What leaves the Mac.** The request, the text in the window, the menus and the steps so far go to Anthropic at each
  step. Blood Drive asks once before the first task, in a terminal, and keeps the yes as `claude_notice` in the
  settings. Without it, a task from another program does not start.
- **Your apps.** Claude, and a model in Ollama's cloud, have the limits of an AI assistant: their own Yes for each app, and no blocked app,
  also if you allowed it. See [safety](safety.md#ai-assistants).
- **Limit.** Each call needs a yes from `allow` first, and its real token counts are recorded. A model without a known
  price is refused. An answer may have 4,000 tokens, thinking included, and take 60 seconds. A request of more than
  90,000 bytes is refused, because Haiku 5.5 costs five times as much from 100,000 tokens on.
- **Estimate.** After a stop, a timeout or a broken answer, no token counts come back, but Anthropic may still charge.
  Then the record has the most that the call can have used, marked `estimated`: one token for each byte of the request,
  and 4,000 for the answer. With Haiku that is about $0.003. If `ask` itself is killed at once (`kill -9`), there is no record.
- **Failures.** If Claude fails, the task ends with the reason. Blood Drive does not try again and uses no other service.
- **The key.** Only the small program `claude/main.swift` reads it. It makes the call with macOS's own URLSession,
  because Blood's own TLS has had no audit. It follows no redirect. The key goes to nothing else.

The request follows Anthropic's documentation of the
[API versions](https://platform.claude.com/docs/en/api/versioning),
[structured outputs](https://platform.claude.com/docs/en/build-with-claude/structured-outputs) and their
[schema rules](https://platform.claude.com/docs/en/build-with-claude/structured-outputs/schema-rules),
[effort](https://platform.claude.com/docs/en/build-with-claude/effort),
[stop reasons](https://platform.claude.com/docs/en/build-with-claude/handling-stop-reasons),
[errors](https://platform.claude.com/docs/en/api/errors) and
[prices](https://platform.claude.com/docs/en/about-claude/pricing). No test calls the real service.

## What it can't do, whatever the model says

- It has only these actions: open, close, go to a web address, press, scroll, type, submit, choose, set and wait. `submit` is Return
  in a text field that is in the latest list. Outside a real search field the user is asked first.
- A button, field, checkbox or menu item must be in the latest list. Others are not sent.
  A menu path may leave out a level if only one item fits. The full path is what is checked and logged.
- Text from the screen is quoted as data in the prompt. A model can still believe it, so the other
  checks do not depend on that.
- Blood Drive asks about each app the first time, also before it opens it or reads its window. A No
  ends the task. An app on the never-touch list, such as System Settings, ends it without a question.
- Every action goes through the socket, so the [safety question](safety.md) applies. The brain
  can't answer it. A No ends the task.
- A step that failed twice is not tried a third time. The error codes `declined`, `not_trusted`,
  `blocked_app` and `bad_settings` end the task at once. Any other error is a failed step.
  For `not_trusted`, the message says which app macOS refused and which page in System Settings to open.
- A request that ends with "never mind" does nothing, and no model is called.

If the Blood Drive that runs is too old, `ask` says so and does nothing. It never quits that app itself.

It can still do the wrong harmless thing, such as press another button in the window. The question
covers only names that look risky.

## Known limits

- The rules for writing, Find and the clipboard know English requests and English names of menu items only. In
  another language, the model can still choose Cut or Copy, and that replaces what is on the clipboard.
- For "delete the text and type ..." the small model can choose Cut or Copy instead of typing. That is
  refused now, but it can still give up after it.
- A request for a file that does not exist can lead it to File > Open. That would open whatever is selected.
- It sometimes says "I cannot tell" although the answer is in the window.
- It does not always start: it can open the right app and then give up.
- A model can choose a menu item that only opens a submenu, such as Edit > Find. It hears that nothing changed, but
  not that it must choose an item inside. In the simulated TextEdit, `qwen3.6:35b-a3b-mxfp8` gave up after that three times.
- Replace All runs only once in a task for the same two words in the same document, because a second time would change
  "northern" to "northernern". Replace for one place is refused if the new word contains the old one, because it
  could find the new word again. So a request for only one such place can't be done this way. Nobody has checked how
  the real TextEdit goes on at the end of a text. These rules know English names only.
- A signature is known by a line with two hyphens before it. Without that line, a message with only a signature does not count as empty.
- Who gets a mail is read from the window. If an app shows only a name and no address, "send it" says that it sees no address. Click Send by hand then.
- A search field without a name can be used if it is the only search field in the window. The model knows it as
  "Search". In Dictionary, a check without a model typed a word there and pressed Return. The word showed after the
  typing already, so what Return adds is not known. Other text fields without a name can't be used.

## Stop

`blood-drive stop`, Control-C or the end of the program that reads its events stop it. It then closes
the connection to the model, so a late answer is dropped, and the app refuses actions that were on
their way.

## Privacy and usage

Every model call is counted, also local ones, as [usage](usage.md) says. A cloud model needs a
yes from `allow` before each call. Blood Drive does not log the request, the screen or typed text. The steps
name controls, but not the text that is typed. The action log has every action of a task, with the
names of buttons and menu items. It has no field names and no typed text. A request on the command line is visible to other
programs of the same user while it runs. Use `-` to read it from standard input.

Ollama itself can keep more. By default, Ollama 0.40.26 saves the state of MLX models' conversations in
`~/Library/Caches/ollama` for about a day, up to 10% of the disk. The request and the text in the window can be
recovered from it. To turn that off for every program that uses Ollama, set `OLLAMA_KV_CACHE_DISK_SIZE=0` for the
Ollama server and restart it. For Ollama from Homebrew, put that line in `~/.homebrew/services/ollama.env`, then run
`brew services restart ollama`. Check the folder afterward, because old files can still be there. See the
[Ollama FAQ](https://github.com/ollama/ollama/blob/v0.40.26/docs/faq.mdx#how-do-i-control-the-mlx-conversation-cache).

Other programs can hand over a task with `--events`. See [protocol](protocol.md).

## Tests

`./brain_test.py` uses fake servers for Ollama and Claude, a made-up key and a fake app. It never reads the Keychain. `./brain_test.py time` measures the loop
without the model. `./brain_bench.py` measures a real model on simulated apps.
`./brain_bench.py --model claude-haiku-5-5 --pay` does that with real calls to Anthropic, and stops before they cost
more than $0.50. These costs are in `build/measure/claude.json.spent`, not in your own usage records. `./real_test.py brain` gives five tasks to the real model and real apps. A sixth
checks that System Settings is refused. A person must first answer the question about each app.

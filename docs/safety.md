# What Blood Drive may do, and when it asks

Two checks come before everything that Blood Drive does in another app: may it use this app, and
may it do this action. Both are in the background app, so no client can skip them.

## Which apps it may use

The first time, a window asks "Allow Blood Drive to use Notes?".

At the first start, one window asks about everyday apps together, such as Calculator, Notes and Calendar. It lists the ones on this
Mac, and you can take the mark off each. Browsers, mail and chat apps are in it without a mark, because they show what other people
wrote, or any web page. **Ask for Each App** allows none of them. The same list is in the Settings window, under **Everyday apps**.
Apps on the built-in list below are never part of it. Who used Blood Drive before gets the window once, only with the apps that have no Yes yet.

- Every request asks, also one that only reads the window (`list`), waits, or opens an app. `list`
  without a process ID asks about the app in front. An app is opened only after the Yes.
- One exception: you speak, and you name the app or it is in front. "Go to gmail.com in Chrome" then needs no question about Chrome. That
  holds for this request, and only for the voice app and what it starts. Blood Drive looks at the process that sent the request, so a
  command in Terminal can't claim it. It never holds for an AI assistant, a cloud model, or an app that is never touched, and risky
  actions still ask.
- No is the default, and counts for that request only. Yes is remembered in `allowed-apps.json`.
- Yes is for one program path together with its bundle identifier (such as `com.apple.Notes`). If
  only one of them is the same, Blood Drive asks again. An app that moves therefore asks again.
- macOS runs iPhone apps, and some downloaded apps, from another folder, under `/private/var/folders`.
  The Yes for the installed app counts there only if both have a valid signature and the same code hash (a number that
  Apple's Security framework makes from the program). If one of these is missing, Blood Drive asks as for another app.
  The Yes is saved with the path of the installed app.
- If such an app is updated while the old one runs, the code hashes differ. Blood Drive asks again, and `open` fails
  until you quit the old one. An app that runs from its own folder does not ask after an update.
- An app without an identifier asks each time.
- If the process becomes another program during a request, nothing more is done, and what was read
  is not given to the client.
- `blood-drive apps` shows both lists. `blood-drive apps forget com.apple.Notes` takes a Yes back.

### Apps that are never touched

Passwords, Keychain Access, System Settings, known password managers, banking apps, terminals,
Script Editor, Automator and Shortcuts get the error `blocked_app`, without a question. A terminal can
run any command, and so can the last three, so a Yes for one would be a Yes for everything. The list is in `control/never.blood`, with the source of
each identifier. For a few, the only source is Homebrew's description of the app.

One match is enough to block: the identifier, a longer one that starts with it and a dot, or the path.
The path of an app also blocks every app with the same file name or the same identifier, in any folder.
A helper app inside a blocked app is blocked too.

In the Settings window, each of these apps that is on your Mac has a button to allow it, after a warning. When you ask for one
by voice, Blood Drive says that it is blocked and opens that page. It never asks for this in its question window, because text on the
screen could make the AI model bring up that question.

Only you can change this, in `settings.json` or the Settings window:

| Key | Value |
|---|---|
| `blocked_apps` | More apps to block: identifiers, or full paths of an app or program. In the Settings window, this is **Block App…**. |
| `unblocked_apps` | Identifiers to take off the built-in list. Blood Drive then asks, as for any app. `blocked_apps` wins. It never counts for an AI assistant. |
| `added_apps` | Apps that you picked with **Add App…** in the Settings window: `path`, `bundle_id` and `names`, the other names that you say for it. That counts as your Yes, in any folder. The blocked lists win. It never counts for an AI assistant, and closing and risky actions still ask. |
| `everyday_apps` | Apps that you allowed together: `path` and `bundle_id`. The same rules as for `added_apps`. An app on the built-in list does not count here, also if it is in `unblocked_apps`. |
| `confirm` | `risky` (the default) or `every`. See below. |

No request can allow an app, take one off the list or change a setting. `forget` can only take a
Yes back. Settings count from the next request.

Some windows are always refused, whatever the settings say: Blood Drive's own (`own_window`), the
voice app with its Settings window, and the macOS program that shows the questions. The voice app is
known by its identifier and by its file name `BloodVoice`, in any folder. `control/permission.blood`
has these names in one place.

### If a file is damaged

- `settings.json` can't be read, or `blocked_apps` is wrong: no app is touched (`bad_settings`).
- `confirm` is wrong: Blood Drive asks before every action, and the question says why.
- `unblocked_apps` is wrong: the whole built-in list applies.
- `allowed-apps.json` is damaged: Blood Drive asks about each app again.

### What this can't stop

- Another program that runs as you can change these files. So can an app that you allow, if it can edit
  files or run commands: a text editor, or a code editor with a terminal in it.
- A bank's website in a browser is not recognized. If you allow the browser, that covers all its pages.
- Banking apps and password managers that are not in the list. Add them to `blocked_apps`.
- The process is checked right before each action. If it becomes another program in the moment
  between, that one action can reach the new program.
- An app can claim any identifier. The path must match too. Blood Drive checks a signature only for an app under
  `/private/var/folders`.
- The code hash covers the program, not the other files next to it. Somebody who can change those files as you
  can also change `allowed-apps.json`.

### AI assistants

A request can say that it is for an AI assistant, such as Claude Code. Then that assistant needs its own Yes for each app, in
`allowed-for-assistants.json`, and the question says where the text goes. For the Claude app,
it also says that a Yes covers Claude sessions elsewhere that come through that app. Apps in which an assistant could approve itself or run
commands are refused. `ASSISTANT_APPS` in `control/permission.blood` has them. All apps on the built-in never-touch list are refused too,
also those in `unblocked_apps`. See [assistants](assistants.md).

The same holds for `blood-drive ask` with a model that is not on this Mac: Claude, or a model in Ollama's cloud. The questions call it
"Claude with your API key" or "Ollama Cloud".

## Which actions ask

With `"confirm": "every"`, Blood Drive asks once for each request that acts, and shows all its actions
in order. `list` and `wait` change nothing, so they do not ask. If the actions do not fit in the
question, the error is `too_long` and nothing is done. There is no setting that never asks.

The clear words of the user are a Yes for some of these. After "close Safari", "click Send" or "click Post" by voice, there is no question, if the
whole name of the button was said. Deleting, paying, overwriting, restarting and changes to the Mac still ask, because one word that was heard wrong
would be hard to undo. A step that a model chose always asks, and so does each step for an assistant. A change to the Mac is a new default browser, a
permission, or an installation. If the user corrected themselves and a model wrote the sentence again, its words are no Yes either.

With `risky`, Blood Drive asks before it presses a button, chooses a menu item, sets a checkbox or types into a
field with a name that looks like one of these:

- Sending: Send, Submit, Reply
- Paying: Buy, Pay, Place Order, Subscribe
- Deleting: Delete, Move to Trash, Remove, Clear, Discard
- Publishing: Publish, Post, Go Live
- Overwriting or throwing changes away, only on buttons and menu items: Replace, Revert, Reset, Restore, Format. The Replace button
  of a Find bar asks too, because it has the same name as the one that overwrites a file.
- Services: every item in the Services menu of an app, in the languages of macOS, because it starts other apps or your own scripts
- Ending something, only on buttons and menu items: Restart, Shut Down, Log Out, Sign Out
- Only in Finder, moving or changing files: Move, Rename, Replace, Merge, Keep Both, Put Back, Undo,
  Redo, New Folder with Selection

Typing in Finder asks too, except in the Search field, because a file name is also a text field.
Finder's Window menu does not ask for these words, because Move & Resize touches no file. The words
come from the titles in Finder's own files on macOS 27.2. Empty Trash, Delete Immediately, Move to Trash and Erase Disk ask in every
app. Copy, Paste, Duplicate, Compress, Make Alias, Tags and Eject do not ask.

Return in a text field (`submit`) can send a message or a form. So it always asks, with one exception:
the field itself says through Accessibility that it is a search field (role `AXTextField`, subrole
`AXSearchField`). Its label does not count, because a chat box can be called "Search". A search field
with a risky name still asks. A search field without a name is used only if the window has no other search
field, and the same rules apply. The question then says "the search field without a name". Blood Drive looks at the field before the question and again right before the
action, and does nothing if it is another field or another kind now. It uses Accessibility's own action
for Return, `AXConfirm`. Password fields are refused.

A click by number, a selected row and a click by name follow the same rules as a button. Two other kinds have rules of their own:

- **Keys.** Keys that move, look or edit text, such as Tab, Page Down and Command+C, do not ask. Return, Space, Delete, Paste and Close Window
  do not ask if you said them yourself, and ask if a model chose them. Every other key asks, and so do Return, Delete, Paste and Undo in Finder.
- **Web addresses.** An address that you said does not ask. One that a model chose does, because an address can carry text away.

In a web page, the local model may press only what has a word of your request in its name, and type only your own words into a search field.
The text of a page can still mislead it, so the questions above stay.

The full lists are in `control/safety.blood`. They match whole words in any letter case, so
"Send" asks and "Sender" does not. The app checks every name in a request before its first action.

## The window

- It is a small program of its own, `question/main.swift`. It names the app and, for an action, the exact button. If it can't
  start, macOS shows the question in its own window, which takes only the mouse for Yes.
- There is no countdown.
- With the mouse: click No or Yes.
- With the keyboard: Control+Option+A brings the window to the front, and answers nothing. No is marked. Tab or the
  arrow keys mark the other button, and Return or Space answers with the marked one. Escape is No. If another app has that
  shortcut, a click on the window does the same.
- The window never takes the keyboard by itself. After the shortcut or a click, its program is the app in use, and when the
  window closes, the app from before is in use again. Keys count only while both the program and its window have the keyboard. At the front, it ignores keys until none came for 0.7 seconds, so what you type for
  another app answers nothing.
- A key counts only if macOS says that it comes from a keyboard. Each key event has the number of the process that sent it, and 0
  stands for the hardware. `question/Keys.swift` has the rules, and `question/test.sh` tests them.
- `question/software_keys_test.py` tests this with the real window. On December 30, 2026, on macOS 27.3.1 (26C91), the window refused
  the keys that a program sent at the HID tap, the session tap and the annotated session tap, directly to its process, and by System
  Events. It also refused them when the sender had written "keyboard" into the event. In that run, another app came to the front
  during one way, keys to the process without such a false value, so it was skipped. An earlier version of the window had refused those.
- On the same day, typing in the terminal answered nothing, and Control+Option+A, Tab and Return on a real keyboard gave a Yes.
  Other versions of macOS are not tested, so repeat the test there.
- VoiceOver is not tested.

### By voice

- While you hold the talk key, you can say "yes" or "no". The whole sentence must be the answer: "yes, but use Mail" is none, and the
  question stays. Without the key, a spoken "yes" does nothing.
- It counts only for what you asked for yourself in this talk, never for a question of an AI assistant.
- It counts only after the question was on the screen for a second.
- Only the voice app can bring it. Blood Drive checks which process sent it, and refuses programs that the voice app started too,
  because a model works in those.
- It does not know your voice. Somebody next to you could say "yes" while you hold the key.
- Not with Gemini, because Google then decides what was said.
- A window that can't be shown is a No. So is a stop, or a client that disconnects.
- A Yes to an action counts for that one request.
- No other request answers it, because an AI client could then approve itself. Blood Drive
  also refuses to press anything in the program that shows the window, in both of them.

## The exemption

Calculator's keys Clear, All Clear and Delete do not ask. They only change the number on the
display. The exemption is for the Calculator that comes with macOS, by its exact path.

## What it can miss

This check reads names. It is a help, not a guarantee.

- Names in other languages. The lists are in English.
- Buttons without a name, or with an unusual one, such as "Let's go" or a paper plane picture.
- A button that says OK or Continue in a window that deletes something.
- An app that gives a button a harmless name on purpose.
- An app or web page that says a field is a search field when Return there does something else.
- Other programs. A program with its own Accessibility permission can press Yes itself, or send a click.

## For a new kind of request

A new request that reads or changes anything in an app must pass the app check first, also if it
only reads the screen.

1. Add it to `subject_of` in `control/actions.blood`, which says which app a request is about. The
   build fails until you do. Finding the app must read nothing in it.
2. `perform` then calls `enter`, which checks the app and gives an `Entry`. Do all work after that.
3. For a request that reads, call `entry.still()` after the reading and before the reply. Before each
   act, call it too.
4. Add the request to `EVERY_KIND` in `control_test.py`. It then gets the tests for No, for the
   never-touch list and for the own windows.
5. Every question must go through `ask_user` in `control/permission.blood`.

## For a new kind of action

Every action must also call `control.check` once for each request, with all it will do, before it
acts. `check` needs the `Entry`, so nobody can call it without the app check.
The kinds are `Press`, `Choose` (a menu item), `Type`, `Set` (a checkbox) and `Open` (an app).

- `enter` needs to know which app it is about: a process, or for `Open` the program file of the app
  that was found. If macOS gives no program file, `enter` refuses with `no_app`.
- `Close` asks every time, unless the user themselves said "close" and the name of the app by voice, because work that is not saved can be lost. It reads no window, so there is no
  second question about the app.
- `Open` asks about the app, but its action is never risky. With `every` it asks like the others.
  After the start, Blood Drive compares the program file of the new process with the checked one.

- After a `declined` or `stopped` fault: do nothing, reply with that fault, and do not try again.
- After it returns: find each target again before you act on it. The window can change while the
  question is open. If the target is gone, or its name or its app differs, do nothing.
  `control/actions.blood` does this for all kinds: it pins the control before the question. If
  another control has the name afterwards, or the number of matches differs, the reply is
  `changed` and nothing is done. Two cases have no such protection. A button that a request's
  own earlier press brings up is found by its name only. An app can also reuse one control for
  new content, for example a row in a list.
- `Type` looks for a risky field name, and for line breaks and control characters in the text. Words
  in the text do not ask, because they do nothing by themselves. Never store or log the text.
- Key events of `keys` go only to the process of the app that was checked, never to the whole system. The question window refuses them too.
- `mac` is for the Mac itself: volume, music, brightness, screenshot, lock, Mission Control, the app before, the browser, time and battery.
  It takes one name from a fixed list, never text or keys, and nothing on it deletes, sends or opens a file, so it asks nothing. It takes no
  `caller`, and no model gets it. Only the voice app and what it starts may use it, because a picture of the screen would else give any program
  what macOS keeps behind its Screen Recording permission. The program `mac_things/main.swift` does it. A few of these are keys for macOS, so they do go to the whole system.
- Keep one worker for all actions, so that nothing else runs while a question is open.

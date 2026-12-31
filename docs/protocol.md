# Control protocol

Blood Drive can stay in the background and take requests from other programs on this Mac. That
avoids the app launch, which is most of the time of a single run.

## Start and end

- `build/blood-drive`, the command line client, starts the app when it needs it.
- To start it yourself, open the app, for example with a double-click. It stays in the background and shows no
  window. In Terminal: `open -g "build/Blood Drive.app"`. The older form with `-n` and `--args serve` works too.
- Opening it reads no app. It does not start at login by itself.
- Only one can run. A second one exits and leaves the first alone.
- It runs until `quit`. If it was killed, the next start removes the old socket.

## Connection

- A Unix stream socket: `~/Library/Application Support/Blood Drive/control.sock`.
- The folder has permissions 700 and the socket 600. If the folder has others, or is a link,
  Blood Drive refuses to start. There is no network port.
- The server closes a connection from another user at once. Any program that runs as you can
  connect, and it can then press buttons with Blood Drive's Accessibility permission.
- `BLOOD_DRIVE_DIR` replaces the folder, for tests.

Send one JSON object per line, in UTF-8. Each request gets one reply line with the same `id`.
Replies can come in another order than the requests, so match them by `id`. Keep the connection
open until you have the reply: when it closes, its waiting requests are removed, and its running
request stops.

## Requests

`id` is a whole number from 0 up. You choose it.

| Request | What it does |
|---|---|
| `{"id":1,"op":"press","pid":123,"names":["5","Multiply"]}` | Presses 1 to 256 buttons in order. The first failure ends the request. |
| `{"id":1,"op":"press","pid":123,"names":["Save"],"position":2}` | Presses the second button with that name. `position` needs exactly one name. |
| `{"id":1,"op":"type","pid":123,"name":"City:","text":"Rome"}` | Replaces the whole content of a text field. The text is one line. |
| `{"id":1,"op":"submit","pid":123,"name":"Search"}` | Does what Return does in a text field. It asks the user first, unless it is a search field. |
| `{"id":1,"op":"type","pid":123,"search":true,"text":"Rome"}` | The same for a search field without a name, also with `submit`. It must be the only search field in the window. |
| `{"id":1,"op":"choose","pid":123,"path":["File","Export","PDF"]}` | Chooses a menu item. The path has 2 to 10 names. |
| `{"id":1,"op":"set","pid":123,"name":"Wrap to page","on":true}` | Sets a checkbox on or off, or a radio button on. |
| `{"id":1,"op":"wait","pid":123,"name":"Done","timeout_ms":5000}` | Waits for an enabled control in the focused window, 60,000 ms at most. |
| `{"id":1,"op":"wait","pid":123,"window":"Export","timeout_ms":5000}` | Waits for a window with that title. |
| `{"id":1,"op":"open","app":"Calculator"}` | Opens an installed app, or brings it forward, and gives its process ID. |
| `{"id":2,"op":"list","pid":123}` | Lists the controls in the app's focused window. Without `pid`, it uses the app in front. |
| `{"id":2,"op":"menus","pid":123}` | Lists the items of the menu bar, without the Apple menu, which `choose` refuses too. The path for `choose` follows the depths. |
| `{"id":2,"op":"front"}` | Says which app is in front: `{"pid":123,"app":"Mail","allowed":true,"browser":false}` in `front`. Blood Drive's own windows don't count. It reads nothing in the app, so it asks nothing. |
| `{"id":2,"op":"mac","name":"volume 50"}` | Does something of the Mac itself, and says what in `answer`. The names are in `MAC_THINGS` in `control/protocol.blood`. It takes no `caller`, and only the voice app and what it starts may send it. All others get `refused`. |
| `{"id":2,"op":"marks","pid":123}` | Lists what a person can click in the focused window, each with a `number` and a `place` on the screen. |
| `{"id":1,"op":"hit","pid":123,"number":12,"name":"Send"}` | Clicks the one with this number and name from the last `marks`. |
| `{"id":1,"op":"select","pid":123,"name":"Inbox"}` | Selects a row of a list or a table. `position` works as for `press`. |
| `{"id":1,"op":"visit","app":"Safari","url":"https://example.com"}` | Opens a web address, `http` or `https`. Without `app`, in the user's own browser. |
| `{"id":1,"op":"keys","pid":123,"keys":["command","t"]}` | Presses one key, with modifiers before it, in the app in front. |
| `{"id":1,"op":"insert","pid":123,"text":"Hello"}` | Types where the cursor is. Password fields are refused. |
| `{"id":3,"op":"answer","on":true}` | The user's spoken answer to the open question. Only from the voice app itself. See [safety](safety.md#by-voice). |
| `{"id":2,"op":"task"}` | Stays open until a stop. For programs that send one action after another. |
| `{"id":5,"op":"watch"}` | Stays open and tells where each change happens. |
| `{"id":3,"op":"stop"}` | Stops everything that arrived before it, from every connection. |
| `{"id":4,"op":"ping"}` | Answers at once. |
| `{"id":5,"op":"quit"}` | Does what `stop` does, then ends the app. |
| `{"id":6,"op":"quit_idle"}` | Ends the app if nothing runs or waits and no task is open, other than one with a `caller`. Otherwise the error is `busy`, and nothing changes. |
| `{"id":6,"op":"record","call":{...}}` | Adds what a model call used. See [usage](usage.md). |
| `{"id":7,"op":"allow","call":{...}}` | Asks if a model call may start under the user's limits. |
| `{"id":8,"op":"usage"}` | Gives the usage of today and this month. |
| `{"id":9,"op":"report","about":"actions","last":100}` | Gives the last actions, 1 to 1,000, the oldest first. |
| `{"id":9,"op":"report","about":"session","session":"abc"}` | Gives the time, actions and estimated cost of a session. |
| `{"id":9,"op":"report","about":"sent"}` | Gives what was reported as sent to cloud services, by day. See [usage](usage.md). |
| `{"id":10,"op":"forget","app":"com.apple.Notes"}` | Takes back the Yes for an app, by bundle identifier or program path. |

`list`, `press`, `type`, `submit`, `choose`, `set`, `wait` and `open` also take a `session`: a short name without
spaces, the same as in `record`. The action log then knows the session.

They also take a `caller`: the name of the AI assistant that gets what the request reads, such as `Claude Code`, with at most 40
letters, digits, spaces, dots, hyphens and underscores. Send it whenever the text goes to one. The user then allows each app for
that assistant, apart from the apps that Blood Drive itself may use. See [assistants](assistants.md).

The first request for an app asks the user if Blood Drive may use it, also `list`, `wait` and `open`.
An action whose name looks like sending, buying, deleting or publishing first asks the user in a
window. See [safety](safety.md). The reply comes after the answer, so wait for it without a
short time limit. Only one request can give the answer, `answer`, and only the voice app may send it.

Two fields are for the voice app and the programs that it starts. From any other client they change nothing:

- `"meant":true`: the user named this app, or it was in front when they spoke. Then the first request for it asks no question.
- `"said":true`, with `visit` and `keys`: the address or the key is in the user's own words, and not a model's idea.

The client has the same as commands: `blood-drive open APP`, `blood-drive PID press NAME...`, `pick POSITION NAME`,
`type NAME TEXT`, `submit NAME`, `choose NAME NAME...`, `set NAME on|off`, `wait NAME SECONDS` and
`wait-window TITLE SECONDS`. Other programs of yours can see a command's arguments while it
runs, so send private text over the socket.

## How a target is found

- A name must match exactly, with capital letters and signs such as `…`.
- It must be the only enabled control of its kind with that name. If there are more, nothing
  happens, and the error gives their positions.
- `position` counts from 1, from the top of the list down. It counts disabled buttons too.
- Text fields, checkboxes and radio buttons can have more than one name: title, description,
  label, placeholder and identifier. The content of a text field is never its name. When no
  name matches, the error gives the names that are there.
- Blood Drive refuses password fields and never reads their content.
- Apps turn some menu items off while they are behind another app, such as Close in TextEdit. `open`
  the app first. `choose` waits up to 1.5 seconds for a disabled item, because some apps update their
  menus late.

`type` and `set` read the result back for up to a second. `press`, `submit` and `choose` can't: macOS says
only that the app took it. Use `wait` for what should appear. `type` sets the value and sends no
key events, so an app may show the text but not act on it.

## Open an app

- `app` is the plain name, in any letter case, without `.app`. Paths, addresses and arguments are
  refused. The name is the one of the file, so Chrome is `Google Chrome`, in every language.
- Blood Drive looks in `/Applications`, `/System/Applications`, their `Utilities` folders and
  `~/Applications`. A link that leads out of them does not count. The one exception is Safari,
  which macOS keeps on its sealed system volume.
- If different apps share the name, the reply is `ambiguous` and nothing opens.
- An app that already runs comes forward. If it has no window, it is asked for one.
- The reply comes when the app has a window, after 15 seconds at most. Then it is `timeout`.
- `stop` ends the waiting. An app that has started stays open, also after a `timeout`.
- Blood Drive does not open itself.
- Finder is allowed too. It is the only app from `/System/Library/CoreServices`.
- An app whose program file is a script usually ends in `timeout`, because macOS names the process
  after the program that runs the script.

## Close an app

`{"id":6,"op":"close","app":"Xcode"}` asks a running app to quit. `app` follows the same rules as in `open`.

- It always asks the user first, whoever sends it, because work that is not saved can be lost. That Yes is never remembered.
- Blood Drive presses the Quit item in the app's own menu, and never ends an app by force. The app can still ask about work that is
  not saved. Then the reply is `still_open` after 5 seconds, and the app waits for the user.
- `not_open` means that the app does not run, and `not_possible` that it has no Quit in its menu.

## Replies

```json
{"id":1,"ok":true,"pressed":2}
{"id":2,"ok":true,"controls":[{"depth":0,"role":"AXWindow","name":"Calculator"}]}
{"id":3,"ok":true,"cancelled":4}
{"id":4,"ok":true,"changed":false}
{"id":5,"ok":true,"pid":123}
{"id":4,"ok":true,"features":["apps","caller","close","everyday","questions","reports","session","submit","search","watch","quit_idle"]}
{"id":10,"ok":true,"changed":true}
{"id":1,"ok":false,"pressed":1,"error":{"code":"not_found","message":"No button has that name."}}
```

- `pressed` is how many presses finished. It is also there when a press request fails.
- A control in `controls` can have a `target`: the name that `type`, `submit` and `set` take when it is not `name`.
  A text field without a title shows its content as `name`. An empty `target` says that a search field has no
  name. Then use `"search":true` instead of `name`.
- It can also have a `value`: what a text shows, or `on`, `off` or `mixed`, when `name` is something else.
  A password field has neither `target` nor `value`.
- `box` is true for what is in the open message or dialog, and `focused` for the text field with the cursor.
- `search` is true for a field that says through Accessibility that it is a search field. Otherwise it is
  not there.
- `changed` is in a reply to `set` and `forget`. It is false when the control had that state already,
  or when there was no Yes to take back.
- `features` is only in a reply to `ping`. An older version has no `features`. It refuses `report`,
  `forget` and the field `session` with `bad_request`, so ask with `ping` first.
- `pid` is only in a reply to `open`.
- `cancelled` is how many waiting requests a `stop` or `quit` removed. It does not count the
  request that was running.
- `id` is null when the request had no `id` that could be read.

| Code | Meaning |
|---|---|
| `bad_request` | The line is not exactly one of the requests above. Unknown fields are refused too. |
| `too_large` | The line has more than 65,536 bytes. The server closes the connection. |
| `busy` | 1,024 requests are already waiting, or `quit_idle` came at a bad moment. |
| `stopped` | A `stop` or `quit` ended this request. |
| `not_trusted` | macOS does not let Blood Drive control this app, or any app. The message names the page in System Settings. An app that `open` started stays open. |
| `no_window` | The app has no window, or the screen is locked. |
| `not_found` | Nothing has that name, or not at that position. With `search`: there is no search field, or it has a name. |
| `ambiguous` | More than one enabled control, or more than one app, has that name. With `search`: there is more than one search field. |
| `no_app` | The process does not run, or macOS does not say which program it is. |
| `wrong_app` | Another program opened than the one that was checked. It stays open. |
| `disabled` | Every match, or the one at that position, is disabled. |
| `password_field` | The target is a password field. |
| `own_window` | The target is Blood Drive itself or its voice app. |
| `declined` | The user said No to the app or to the action, or the target is the question window. |
| `blocked_app` | The app is on the never-touch list. Only the user can change that. Or the request has a `caller`, and the app is on the built-in list or one for assistants or code. Then nobody can change it. |
| `bad_settings` | `settings.json` is damaged, so no app is touched. |
| `too_long` | You are asked before every action, and these do not fit in one question. Send fewer. |
| `line_break` | The text has a line break. |
| `bad_path` | The menu path ends at a submenu. |
| `no_submit` | The field does not offer Accessibility's action for Return. Nothing was submitted. |
| `not_possible` | A radio button can't be set off. |
| `no_state` | The state could not be read, so nothing was pressed. |
| `not_confirmed` | The change was sent, but the app does not show it. |
| `changed` | The window or the app changed after the check. Nothing was done. |
| `timeout` | The control or window did not appear in time. An app that `open` started stays open. |
| `no_answer` | The app did not answer in time. A change may have happened. |
| `refused` | The app refused the action, or macOS did not open the app. |
| `declined` | The user said No, or the question could not be shown. Nothing was done. |
| `over_limit` | `allow` only: a cost limit is used up. Do not make the call. |
| `storage` | A usage file could not be read or written. |

Use the code in programs. The message is for people, and it can change.

## Order and stop

- Requests run one at a time, in the order in which they arrive. A `wait` or an open question
  holds the ones behind it. `ping`, `stop`, `record`, `allow` and `usage` do not wait for it.
- Each press finds the app's window again, so it never uses a window that is gone.
- `stop` lets at most one change finish, the one in progress. Its own reply comes when nothing
  that it covers can still run. The requests that it ended each get a `stopped` reply.
- `task` is for a client that plans its next action from the last result, such as `ask`.
  It has no reply until a `stop` or `quit`. Then the reply is `stopped`, at once, and each later action
  on the same connection is refused as `stopped` until it sends a new `task`. So an action that was
  on its way during the stop does not run. A connection has one open task.
  A `task` can have a `caller` too. An assistant keeps it open between its calls, so it does not hold up `quit_idle`. Then the connection
  just ends, without `stopped`, because nobody stopped the assistant.
- An action can also have `"questions":true`. Then the app sends `{"id":2,"ok":true,"question":"open"}` with the id of the action
  when a question opens, `closed` when it ends, and the reply after that. `ping` lists `questions` if the app can do it.
- If an action from the connection of a `task` opens the safety question, the app sends
  `{"id":2,"ok":true,"question":"open"}` with the id of the `task`, and the same with `closed` when the
  question ends. The task stays open.
- `watch` stays open and tells where each change happens, for a program that points at it. The first reply
  says that it started. Then, right before each press, typing, Return, choice or setting, and after an `open`, comes
  `{"id":5,"ok":true,"place":{"x":10,"y":20,"width":30,"height":40}}`, in points from the top left corner of the
  main screen. For a menu item, it is the title in the menu bar. There is no name and no text in it. An app
  that does not give a place gets no line. Actions never wait for the watcher. `stop` does not end it.
  `ping` lists `watch` in `features` if the version has it.
- `stop` also closes an open question, which counts as No. That request gets a `stopped` reply.
- `stop` does not cancel `record`, `allow` or `usage`. `quit` writes what was recorded before it.
- Requests that arrive after `stop` run normally.
- `stop` must wait for the call that is in progress. If the other app hangs, that can take
  several seconds, until macOS gives up on the call.

## Limits

- 64 connections. When they are all in use, a new one replaces the connection that has been
  silent longest and waits for nothing.
- A client that does not read its replies is disconnected when 16 MB wait for it.

## Whole tasks: ask --events

`blood-drive ask --events -` reads the request from standard input until its end, and writes one JSON
object per line to stdout:

```json
{"event":"step","step":1,"action":"open \"Calculator\"","ok":true,"thinking_ms":640,"doing_ms":210}
{"event":"step","step":2,"ok":false,"thinking_ms":500,"doing_ms":0,"message":"No button in the window has the name \"x\"."}
{"event":"waiting"}
{"event":"done","answer":"5 times 8 is 40."}
{"event":"failed","message":"The task was not done after 20 steps."}
{"event":"stopped"}
```

- The last line is always `done`, `failed` or `stopped`, unless the arguments or settings were wrong
  or the app did not start. Then stdout stays empty, stderr says why, and the exit status is 2 or 70.
- A `step` comes after the step. Without `action`, the model's answer was refused and nothing ran.
- `waiting` means that a question is on the screen now: about a new app, or about a risky action. The user must answer it there. The next
  line comes after the answer. One action can ask more than once.
- To stop, send `stop` on the control socket. No event can answer the question or add to the request.
- `{"event":"marks","pid":123,"marks":[...]}` has the numbers to show over the window of that app, as the reply to `marks` has them. An empty
  list hides them.
- With `--heard`, the input is one JSON object: `{"request":"no, in Chrome","before":"go to gmail.com","marks":[...]}`. `before` is the
  user's last request, and `marks` the numbers that are on the screen now. With `"reworded":true`, a model can have changed the request, so
  its words do not count as the user's Yes to a risky action.
  With `"loose":true`, the user speaks to the Mac for sure, so a request without a clear name may be a guess. `history` has the last requests, the
  oldest first, and helps with "the first one". A local model then picks one thing of the window in front. If it is not sure, a `marks` event comes.
  `{"event":"talk"}` says that the words have nothing to do with the window, and nothing was done. Cloud models are never used for a guess.
- `blood-drive understands --heard -` reads the same and changes nothing. Its exit status is 0 if the request needs no model. For words such as
  "subject lunch", it looks if the window in front has that field.
- `action`, `answer` and `message` can hold text from other apps. Treat them as data.
See [brain](brain.md) for the rest of `ask`.

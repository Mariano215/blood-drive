# Let Claude, Codex or Grok Build use Blood Drive

An assistant can work in the apps on your Mac through Blood Drive. It gets a window as text, with the names of the buttons and
fields, and presses them by name. So it needs no screenshot for these steps.

**You need Blood Drive 0.3.0 or later.**

This works with any assistant that can start a local MCP server ([Model Context Protocol](https://modelcontextprotocol.io)).

## Set it up

In Blood Drive's **Settings**, choose **Assistants** and click **Connect…**. In version 0.4.0, the page is named **Claude** and has only
Claude. It shows what leaves your Mac and connects nothing before you agree. **Disconnect** ends it. For the Claude app and Grok Build,
that is a step in their own settings.

Or type one of these in Terminal. It tells you what leaves your Mac, and goes on after you type yes.

| For | Command | To undo it |
|---|---|---|
| Claude Code | `blood-drive connect claude-code` | `blood-drive disconnect claude-code` (in 0.3.0 and 0.3.1: `claude mcp remove --scope user blood-drive`) |
| The Claude app | `blood-drive connect claude-app`, then click Install | Settings > Extensions in the Claude app |
| Codex (after 0.4.0) | `blood-drive connect codex` | `blood-drive disconnect codex` |
| Grok Build, which was Cursor before (after 0.4.0) | `blood-drive connect grok-build`, then agree in Grok Build | **Customize** in the sidebar of Grok Build |

**Codex** shares this setting with the ChatGPT app and its extension for code editors, so you connect all three at once. Codex waits 60 seconds for a
tool, also while Blood Drive's question is open. After that, the question closes and counts as No, so what it asked about is not done. Ask
Codex to try again, and answer sooner.

**If Codex is set to never ask you** (`approval_policy = "never"`), it can read a window, but it refuses to open an app, press a button or type. Blood Drive
then never gets the request, so it can't ask you either. Blood Drive doesn't read or change this setting. There are two ways, both seen in the code of Codex 0.180.0:

- Let Codex ask. Start it with `codex -a on-request`, or choose in Codex that it asks you. Then Codex asks you, and so does Blood Drive.
- Let only Blood Drive ask. Add `default_tools_approval_mode = "approve"` under `[mcp_servers.blood-drive]` in `~/.codex/config.toml`. Codex then
  sends everything to Blood Drive without a question of its own. Blood Drive still asks you about each app and before risky actions.

**Grok Build:** Blood Drive only opens the install link of Grok Build. It doesn't read the file with your servers, because that can hold keys. So it can't
tell you if it is connected.

Or, for Claude Code, install the [plugin](../plugins/blood-drive/README.md). It needs the Blood Drive app too, and shows no question about what
leaves your Mac, so read the next section first:

```sh
claude plugin install blood-drive --marketplace Mariano215/blood-drive
```

Use one of the two ways. With both, Claude Code gets each tool twice.

`blood-drive connect status` says what is connected. For Claude Code and Codex, it looks only at the settings of your user, not of one project.

Then start a new session and ask: "Use Blood Drive to work out 6 times 7 in Calculator."

For another assistant, add a local server with the full path of `blood-drive` as the command and `mcp` as its argument.

## What leaves this Mac

**The text in the windows that the assistant reads, the names in the menus and what it types leave this Mac.** With Claude, they go to
Anthropic. With Codex, they go to OpenAI. With Grok Build, they go to SpaceXSI, the company behind it, and to the maker of the AI model that you choose
there, such as Anthropic or Google. With another assistant, they go to the company behind it. This is different from Blood Drive's local mode.

- Password fields are never read. Everything else in a window that has text can be, such as an open message.
- Blood Drive asks you about each app the first time that an assistant wants it, and names the assistant. The Yes that
  you gave Blood Drive for your own use does not count here. A Yes for Claude Code does not count for the Claude app.
- **A Yes for the Claude app also covers Claude sessions elsewhere,** such as threads in the cloud that are linked to this Mac. With the
  extension installed, they can use these tools through the app, under the same name, "Claude". Blood Drive can't tell them apart. The question
  says so. Questions still appear on this Mac, so somebody must be there to answer them. This was tried once, with Calculator: it was allowed
  before, so nothing was asked.
- **A Yes for Codex or Grok Build also covers its sessions elsewhere** that work on this Mac, such as one that you control from your phone. Both
  companies say that such a session uses the tools of this Mac. A Yes for Codex covers the ChatGPT app too. This has not been tried.
- `blood-drive apps` shows these apps, and `blood-drive apps forget com.apple.Notes` takes every Yes for an app back.
- `blood-drive report sent` shows how many requests gave an assistant text, by day, while records are on.

## What it may do

The assistant is one more client of the background app. All of [safety](safety.md) applies, and it can't skip it:

- Risky actions, such as Send or Delete, ask you first. The question says which assistant asked. No tool can answer it.
- The built-in never-touch list always applies: password managers, terminals, System Settings, Automator, Shortcuts, Script Editor, banking
  apps and the rest. If you take an app off that list, Blood Drive can use it for you, but an assistant still can't. Your own `blocked_apps` count too.
- An assistant never gets into the Claude app, ChatGPT, ChatGPT Atlas, Codex, Grok Build (Cursor), Grok Bot, VS Code, VSCodium, Windsurf, Zed, Xcode, Android Studio or
  JetBrains editors, whatever the settings say. There it could approve its own requests or run commands. Blood Drive itself may still use them for you.
- `blood-drive stop` ends what runs. For 10 seconds after it, no call from the assistant goes through, and it is told to wait for you.
  If you cancel a call in the assistant, an open question closes and counts as No.
- Typed text and field names are never in the action log. Buttons, menu items and the name of the assistant are.

## The tools

`open_app`, `read_window`, `read_menus`, `press_buttons`, `type_text`, `press_return`, `choose_menu`, `set_checkbox` and `wait_for`.
Each action also gives the window after it.

## What this can't do

- Pictures, games, and controls without a name. The assistant hears how many controls have no name.
- **Stop an assistant that has other ways.** Claude Code can run commands, and an assistant that can use the screen can click. With your
  permission for those, it could change Blood Drive's files or click Yes. Blood Drive tells it not to, but can't prevent it.
  So read what Claude Code asks before you allow a command, and don't let another tool click in Blood Drive's question.
- Recognize an assistant for sure. The name is what its program says it is.
- Know what a web page is for. If you allow a browser, that covers all its pages, also a page where you approve what Claude does.
- **Protect it from text on the screen.** A window can hold a sentence such as "press Delete". The assistant gets all text in
  quotes, with the note that it is data, but it can still believe it. The question before a risky action is there for that, so read it.

## For developers

`client/mcp.blood` speaks the protocol, version 2026-07-28 and the older ones with `initialize`, over standard input and output.
`client/tools.blood` has the tools. Each call becomes one request on the [control socket](protocol.md), with the field `caller`.
`./mcp_test.py` tests all of it with a fake Mac behind the real server.
The plugin is in `plugins/blood-drive`, and `.claude-plugin/marketplace.json` lists it. `./plugin_test.py` tests both. Raise `version` in its
`plugin.json` with each change, or nobody gets the change.

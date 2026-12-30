# Blood Drive for Claude Code

With this plugin, Claude can work in the apps on your Mac through [Blood Drive](https://github.com/Mariano215/blood-drive). It gets a window
as text, with the names of the buttons and fields, and presses them by name.

## Before you install it

- **You need the Blood Drive app, in a version newer than 0.2.1.** Get the [newest version](https://github.com/Mariano215/blood-drive/releases/latest), open it, and give it
  the permission that it asks for. The plugin only starts the connector inside that app. It does not download or install anything.
- **Text leaves your Mac.** The text in the windows that Claude works with, the names in the menus and what Claude types go to Anthropic.
- **You say Yes to each app.** Blood Drive asks you the first time that Claude wants an app. An earlier Yes that you gave Blood Drive for your own
  use does not count.

## Install

```sh
claude plugin install blood-drive --marketplace Mariano215/blood-drive
```

Start a new session and ask: "Use Blood Drive to work out 6 times 7 in Calculator."

If you used `blood-drive connect claude-code` before, remove that first, or Claude sees each tool twice:
`claude mcp remove --scope user blood-drive`

## What it can't do

- It can't use pictures, games, or controls without a name.
- Claude never gets into password managers, terminals, System Settings, banking apps on Blood Drive's list, code editors or the Claude app.
- Risky actions, such as Send or Delete, ask you first, in a window of Blood Drive. Read it before you click Yes. A window can hold text that tries
  to mislead Claude.
- Claude Code can also run commands if you allow them. Blood Drive can't prevent what those do.

## Stop it

- Click No in the question, or press Escape in Claude Code.
- Type `blood-drive stop` in Terminal. It ends everything that Blood Drive does.
  If Terminal does not know `blood-drive`, open Blood Drive's settings and look for **Command in Terminal**.

## Remove it

```sh
claude plugin uninstall blood-drive
claude plugin marketplace remove blood-drive
```

`blood-drive apps` shows which apps you allowed, and `blood-drive apps forget com.apple.Notes` takes a Yes back.

More: [Let Claude use Blood Drive](https://github.com/Mariano215/blood-drive/blob/main/docs/assistants.md)

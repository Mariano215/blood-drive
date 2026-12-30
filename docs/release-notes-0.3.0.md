# Blood Drive 0.3.0

Claude can now use the apps on your Mac through Blood Drive.

## Install or update

- **You have 0.2.1:** click **Update Now** when Blood Drive shows the new version. Your permissions should stay.
- **You have 0.1, or no Blood Drive:** download `Blood-Drive-0.3.0.dmg` below, drag **Blood Drive** to **Applications**, and open it from there. A window shows how to give it its permission. More is in the [README](https://github.com/Mariano215/blood-drive#install).

It needs an Apple silicon Mac with macOS 15 or later.

## What is new

- **Claude Code and the Claude app can use Blood Drive as a tool.** Claude gets a window as text, with the names of the buttons and fields, and presses them by name. Set it up with one of these in Terminal:

  ```sh
  blood-drive connect claude-code
  blood-drive connect claude-app
  ```

  If Terminal does not know `blood-drive`, set up **Command in Terminal** in Blood Drive's settings first.
- There is also a [plugin for Claude Code](https://github.com/Mariano215/blood-drive/blob/main/plugins/blood-drive/README.md). Use the plugin or `connect claude-code`, not both.
- In the window about the permission, **Restart Blood Drive** is now apart from **Open System Settings**.
- After the move from version 0.1, the old folder goes away too, if nothing of yours is in it.
- The app no longer holds the names of the folders that it was built in.

## Before you connect Claude

- **Text leaves your Mac.** The text in the windows that Claude reads, the names in the menus and what Claude types go to Anthropic. Password fields are never read.
- **Each app needs a new Yes.** A Yes that you gave Blood Drive for your own use does not count for Claude. Claude Code and the Claude app each need their own.
- **A Yes for the Claude app also covers Claude sessions elsewhere,** such as threads in the cloud that reach this Mac through that app. Blood Drive can't tell them apart.
- Risky actions, such as Send or Delete, ask you first. Claude never gets into password managers, terminals, System Settings, code editors, the Claude app or the banking apps on Blood Drive's list.
- Text in a window can try to mislead Claude. So read each question before you click Yes.
- Claude Code can also run commands if you allow them. Blood Drive can't prevent what those do.

All limits are in [Let Claude use Blood Drive](https://github.com/Mariano215/blood-drive/blob/main/docs/assistants.md).

## What was tested

- On one Mac with macOS 27.3.1, with this download: one sum in Calculator with Claude Code.
- On the same Mac, with a test copy built from source: both `connect` commands, with one sum in Calculator each, and one sum from a Claude thread in the cloud.
- On the same Mac with macOS 27.2: two more sums in Calculator with Claude Code.
- With real Claude Code and a simulated Mac: filling in a field, a window that tells Claude to press Delete, a No to a risky action, a blocked app, and the plugin with and without Blood Drive.
- On another Mac with macOS 27.3.1: **Update Now** from 0.2.0 to 0.2.1 kept the permissions.

## Not tested yet

- **Update Now** from 0.2.1 to this version.
- Claude in real apps other than Calculator.
- The plugin installed from GitHub.
- A Mac that never had Blood Drive, and macOS 15 to 27.1.
- The start after a restart of the Mac.

This is still early software. Don't use it for anything you can't undo.

SHA-256 of the disk image: `a6ae73a556223fa514ac6431b60defa341a275578ecfefe021520291bafdcb50`

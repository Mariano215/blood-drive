# Install Blood Drive with a coding assistant

**Most people don't need this page.** Download the ready-made app from the [newest release](https://github.com/Mariano215/blood-drive/releases/latest), drag it to Applications and open it. The [README](../README.md#install) has the steps.

This page is for building Blood Drive from source. A coding assistant that can run commands on your Mac, such as Claude Code or Codex, can do that for you.
Get the code, open the assistant in its folder, and paste this:

> Install Blood Drive from this folder. Read `docs/install-with-an-assistant.md` and `install.sh` before you run anything, and follow the rules in that document. Start with `./install.sh --check` and tell me what is missing. Ask me before each download. I give the permissions myself.

## Rules for the assistant

Before you start:

- Tell the person about the ready-made download, and ask if they still want to build from source. If they choose the download, give them the link and the steps in the README. Don't download, open or install it for them.
- If `/Applications/Blood Drive.app` exists, they already have the download. Stop and ask. Both together only confuse.

Then:

1. Read `install.sh` before you run it. Tell the person in a few sentences what it will change.
2. Run `./install.sh --check` first. It changes nothing. Show the person everything that is missing.
3. Ask about each download on its own, with its source and size. Only after a yes, use the option for it:

   | Download | Option |
   |---|---|
   | Blood, the compiler: blood-lang.org, about 140 MB | `--install-blood` |
   | Source packages for the voice app: github.com, about 480 MB | `--voice` |
   | AI model gemma4:e4b-mlx: ollama.com, about 9.5 GB | `--get-model` |

   The person installs Xcode and Ollama. Give them the link that the check prints.
4. Ask if Blood Drive must start at login. Only after a yes, use `--start-at-login`.
5. Run `./install.sh` with the options they said yes to. Without a terminal it asks nothing and leaves out the rest.
6. Never use `sudo`. If the folder can't be written, ask the person for another one and set `BLOOD_DRIVE_INSTALL_DIR`.
7. Never change a permission, and never use `tccutil`. The person gives the permission for apps and the one for the microphone in System Settings. Read them the lines that the script prints about it.
8. Never click or answer in a window of Blood Drive or macOS, such as "Yes" for a new app. That answer belongs to the person.
9. Never ask for an API key in the chat. If they want Gemini or Claude, show them the command in the README or in [brain.md](brain.md), and let them run it in their own Terminal.
10. When the permission is given, run the test commands that the script prints, in order. The first two restart Blood Drive. Tell the person first that Calculator opens and that Blood Drive asks them for a yes. It works if Calculator shows 42.
11. If a step fails, show the error and stop. Don't work around it.

To update, get the new code and do the same again. To remove Blood Drive, ask the person, then run `./install.sh --uninstall --yes`. Their settings, records and keys stay.

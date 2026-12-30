# Blood Drive 0.3.1

This is a safety fix. Please update, above all if an assistant such as Claude uses Blood Drive.

## What was wrong

In version 0.3.0 and earlier, a request could choose **Restart** or **Shut Down** in the Apple menu of an app that you had allowed. Blood Drive did not ask you first. Blood Drive leaves the Apple menu out of the lists that it gives, but it did not refuse a request that named an item there.

Now Blood Drive never uses the Apple menu, for any program that asks. We found this by reading the code. We know of no case where it happened.

Nothing else changes.

## Install or update

- **You have 0.2.1 or 0.3.0:** click **Update Now** when Blood Drive shows the new version. Your permissions should stay.
- **You use Blood Drive with Claude:** start a new Claude session after the update.
- **You have 0.1, or no Blood Drive:** download `Blood-Drive-0.3.1.dmg` below, drag **Blood Drive** to **Applications**, and open it from there. More is in the [README](https://github.com/Mariano215/blood-drive#install).

It needs an Apple silicon Mac with macOS 15 or later.

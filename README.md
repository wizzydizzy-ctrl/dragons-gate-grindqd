# GrindQD

After the script name, use a unique prefix of at least three letters or a singular or plural form. For example, try `grindqd stat` or `grindqd upd`. Ambiguous prefixes list the available choices.

Practice Quickdraw in a Mercenary Guild corridor and train it when the game reports zero uses remaining.

## Install or update

Paste the installer into the Mudlet command bar.

```lua
lua installPackage("https://github.com/wizzydizzy-ctrl/dragons-gate-grindqd/releases/latest/download/GrindQDInstaller.mpackage")
```

```text
grindqd
grindqd start
grindqd stop
grindqd status
grindqd help
grindqd check
grindqd update
grindqd rollback
```

Type `grindqd` by itself to toggle practice. An active run resumes after an update when the same character and room are still loaded.

## Requirements

- Mudlet 5.0 or later with GMCP enabled.
- Start in one of the Mercenary Guild corridors at rooms 1648–1650. Room 1650 is the quiet east dead end.
- Carry one backpack with room for any readied weapon and one practice rock. The rock can be in your carried inventory or backpack. Keep a lantern in the backpack for darkness.
- Keep enough coin on hand for the trainer. Stop other combat automation before starting.

This script sets Defensive on characters with verified stance eligibility. The status box shows whether the current character is eligible.

## What it does

GrindQD checks your equipment, removes hand-held weapons and puts them in your backpack. In light it leaves your shield in place. In darkness it frees the shield hand if needed, takes the lantern out of the backpack and lights it. After the game confirms the rock is ready, GrindQD sends `unready rock` and `ready rock` together. It queues one pair at a time and uses the DGHUD Skills automatic refresh for the remaining uses. Turn on Skills under the HUD’s automatic refresh for a live count. Below five uses it can send a direct `skill` check to confirm progress. It also recognizes the game’s ready-to-train message.

When Quickdraw reaches zero uses, GrindQD walks to the Mercenary Guild trainer in room 1647 and sends `train raise 8`. It waits if the trainer reports a cooldown. After confirmed training it walks back to the room where you started. If the game sends the character to the menu for training, log back in on that character after the game allows it. GrindQD saves the return trip and resumes when GMCP reports the trainer room. It does not log in for you.

GrindQD stops if a command is rejected, the expected reply is missing, or the room changes unexpectedly. `grindqd status` shows a saved training trip. `grindqd stop` while stopped cancels that saved return.

With [Dragon’s Gate Core](https://github.com/wizzydizzy-ctrl/dragons-gate-core) installed, `dgcore status` includes this package and `dgcore update` updates it along with the other installed automations.

## Build

```sh
python3 build.py 0.1.0 --output dist/v0.1.0
```

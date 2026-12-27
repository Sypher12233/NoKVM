# NoKVM

Switch a Dell monitor between two computers from the keyboard, without a separate KVM box.

- Show either computer full screen
- Show both side by side, and flip the sides
- Move the keyboard and mouse to the other computer

> [!IMPORTANT]
> **Tested on one monitor only: Dell U2722DE, firmware M3T106.**
> Switching, side by side and keyboard sharing work on it. The flip and the Linux shortcuts are newer and still being tested.
> Codes and features vary by model and manufacturer, so yours may behave differently.
> Have a different monitor? Follow **[OTHER-MONITORS.md](OTHER-MONITORS.md)** before relying on this.

The scripts send DDC/CI commands to the monitor over the video cable. The keyboard and mouse move through the KVM built into the monitor.

| Script | Runs on | Uses |
|---|---|---|
| `nokvm-mac.sh` | Apple Silicon Mac | [m1ddc](https://github.com/waydabber/m1ddc), [SwiftBar](https://github.com/swiftbar/SwiftBar) |
| `nokvm-linux.sh` | Ubuntu with GNOME | [ddcutil](https://www.ddcutil.com) |

## What you need

- A monitor with DDC/CI turned on (Dell: **Menu > Others**)
- PIP/PBP support, for side by side
- A built-in KVM, to share the keyboard and mouse

| Your monitor | What to expect |
|---|---|
| Dell U2722DE | Default codes match |
| Other Dell | Input switching is likely. Check the split and USB codes |
| Other brands | Input switching may work. Split and USB shortcuts use Dell codes, so expect them not to |

## Wiring (U2722DE)

| Computer | Cable | Monitor port |
|---|---|---|
| Mac | USB-C (picture, power and USB) | USB-C 90W |
| Linux PC, picture | HDMI | HDMI |
| Linux PC, USB | USB-A to USB-C data cable | USB-C data-only |
| Keyboard and mouse | their own cable or dongle | any USB-A port |

Then set **Menu > USB > HDMI assign to** to **USB-C 2**. Without this, the keyboard and mouse stay on the Mac.

## Install

Mac (needs [Homebrew](https://brew.sh)):

```
bash nokvm-mac.sh install
```

It asks you to name the device on each port. Press Enter for any port you don't use:

![Example of the Mac install: monitor check, then naming the device on each port](images/mac-install.png)

*Display IDs are hidden here. Yours will show, so cover them before sharing a screenshot.*

Linux (as your normal user, without `sudo`):

```
bash nokvm-linux.sh install
```

The Linux script expects the Mac on USB-C and the PC on HDMI 1. For other ports or monitors, change the codes at the top of the file before installing.

## Shortcuts

Hold `Ctrl + Option + Cmd` on a Mac, or `Ctrl + Alt + Super` on Linux.

| Key | Mac | Linux |
|---|---|---|
| `1`, `2`, `3`… | Your devices, in the order the menu lists them | `1` Mac, `3` PC |
| `S` | Side by side, press again to flip | Same |
| `0` | Leave side by side | Same |
| `K` | Move keyboard and mouse (side by side only) | Same |

Run `nokvm check` to see what your monitor supports, and `nokvm uninstall` to remove it.

## Troubleshooting

- **Black bars in side by side on the Mac:** set the Dell to 1280 × 1440 in **System Settings > Displays > Advanced > Show resolutions as list**.
- **"No signal":** check the cable is in DisplayPort *in*, not *out*.
- **Monitor not found:** connect directly. Some docks and adapters block DDC/CI.
- **Screen blanks while switching:** this is the monitor changing input, and software can't remove it.

## Credits

Made by [Sypher12233](https://github.com/Sypher12233) and [Claude](https://claude.ai), which wrote most of the code. Not affiliated with Dell.

## Licence

[MIT](LICENSE)

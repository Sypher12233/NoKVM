# NoKVM

Switch a Dell monitor between two computers from the keyboard, without a separate KVM box.

- Show either computer full screen
- Show both side by side, and flip the sides
- Move the keyboard and mouse to the other computer

> [!IMPORTANT]
> **Tested on one monitor only: Dell U2722DE, firmware M3T106.**
> Switching, side by side and keyboard sharing work on it from Mac and Linux. The flip is still being tested.
> **The Windows version is new and has only been tested with a simulated monitor.** Please report problems as an issue.
> Codes and features vary by model and manufacturer, so yours may behave differently.
> Have a different monitor? Follow **[OTHER-MONITORS.md](OTHER-MONITORS.md)** before relying on this.

The scripts send DDC/CI commands to the monitor over the video cable. The keyboard and mouse move through the KVM built into the monitor.

| Script | Runs on | Uses |
|---|---|---|
| `nokvm-mac.sh` | Apple Silicon Mac | [m1ddc](https://github.com/waydabber/m1ddc), [SwiftBar](https://github.com/swiftbar/SwiftBar) |
| `nokvm-linux.sh` | Ubuntu with GNOME | [ddcutil](https://www.ddcutil.com) |
| `nokvm-windows.ps1` | Windows 10 and 11 | Nothing extra |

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
| Linux or Windows PC, picture | HDMI | HDMI |
| Linux or Windows PC, USB | USB-A to USB-C data cable | USB-C data-only |
| Keyboard and mouse | their own cable or dongle | any USB-A port |

Then set **Menu > USB > HDMI assign to** to **USB-C 2**. Without this, the keyboard and mouse stay on the Mac.

**Three computers:** the third can use DisplayPort *in* for its picture. The monitor has only two USB links for computers, so the third needs its own keyboard and mouse, or a software option such as [Deskflow](https://github.com/deskflow/deskflow).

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

Windows (in PowerShell, no administrator rights needed):

```
powershell -ExecutionPolicy Bypass -File .\nokvm-windows.ps1 install
```

It asks you to name the device on each port, then which one is this PC. Use the same names as on the Mac so the numbers match. It adds a tray icon near the clock and starts when you sign in.

## Shortcuts

Hold `Ctrl + Option + Cmd` on a Mac, `Ctrl + Alt + Super` on Linux, or `Ctrl + Alt + Windows` on Windows.

| Key | Mac and Windows | Linux |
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

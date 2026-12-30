# Using a different monitor

The default codes come from a **Dell U2722DE**. Follow these steps to find yours.

> [!WARNING]
> - Only send the codes described here. Other codes can change or reset monitor settings.
> - If you end up on a blank input, use the monitor's own buttons to go back.
> - Use a computer with its own screen, such as a laptop, so you can still see the terminal.

## Step 1: Check your monitor

1. Find the exact model number on the back label.
2. Look in its manual for **DDC/CI**, **PIP/PBP** (side by side) and **KVM**.
3. Turn DDC/CI on in the monitor's menu.
4. Connect directly, without a dock or adapter.

No PBP means no side by side. No KVM means the keyboard and mouse can't move through the monitor, but a software option such as [Deskflow](https://github.com/deskflow/deskflow) can share them.

## Step 2: Check your computer can talk to it

**Mac**

```
brew install m1ddc
m1ddc display list
m1ddc display 1 get input
```

Replace `1` with your monitor's number from the list, here and in every step below.

**Linux**

```
sudo apt install ddcutil
sudo ddcutil detect
sudo ddcutil getvcp 60
```

**Windows**

```
powershell -ExecutionPolicy Bypass -File .\nokvm-windows.ps1 check
```

A number or input name means it works. An error means DDC/CI is off, blocked by an adapter, or not supported. Stop here if you can't get past it.

## Step 3: Find your input codes

**Linux:** run `sudo ddcutil capabilities` and look for **Feature: 60 (Input Source)**. It lists the codes your monitor says it accepts.

**Mac:** choose each input with the monitor's buttons and run `m1ddc display 1 get input` each time. Write down the number.

**Windows:** choose each input with the monitor's buttons and run `check` again each time. The number is in brackets after **Input now**.

Common codes:

| Input | Mac and Windows | Linux |
|---|---|---|
| DisplayPort 1 | 15 | 0x0f |
| DisplayPort 2 | 16 | 0x10 |
| HDMI 1 | 17 | 0x11 |
| HDMI 2 | 18 | 0x12 |
| USB-C | 27 | 0x1b |

If the Mac shows a number above 255, use the remainder after dividing by 256. For example, 3855 becomes 15.

## Step 4: Test one switch

Use an input that has a computer connected and awake.

```
m1ddc display 1 set input 17       # Mac
sudo ddcutil setvcp 60 0x11        # Linux
```

If nothing happens, your monitor may use a maker-specific command. Some LG models do: m1ddc calls it `input-alt`, and these scripts don't support it.

## Step 5: Find the side by side code (Dell only)

1. Turn on 50/50 side by side in the monitor's menu.
2. Read the code:

```
m1ddc display 1 get pbp            # Mac
sudo ddcutil getvcp E9             # Linux, use the last value (sl)
```

3. Turn side by side off, then test it:

```
m1ddc display 1 set pbp 36         # Mac, use your number
sudo ddcutil setvcp E9 0x24        # Linux, use your code
```

On other brands, skip this step and Step 6. The same command numbers may do something else.

## Step 6: Test the USB switch (Dell with KVM only)

1. In the monitor's menu, assign each video input to the USB port that goes to the same computer.
2. Turn on side by side, then run:

```
m1ddc display 1 set kvm 65280      # Mac
sudo ddcutil setvcp E7 0xff00      # Linux
```

The keyboard and mouse should move to the other computer. If not, the menu setting alone may still move them when you switch inputs.

## Step 7: Put your codes in

**Mac:** run `bash nokvm-mac.sh install`, then open `~/.config/nokvm/config` in a text editor. Change only what differs:

```
input|27|Mac
input|17|PC
split|yes
usb|yes
split_code|36
usb_code|65280
display|1
```

- `input|code|name`: one line per computer
- `split` and `usb`: set to `no` to hide what your monitor can't do. Non-Dell monitors should use `no` for both
- `split_code`, `usb_code`: only needed if yours differ from the values above
- `display`: your monitor's number from Step 2. Needed for other brands if you have more than one external monitor

Running `nokvm setup` again rewrites the `input`, `split` and `usb` lines.

**Windows:** run the install, then open `%LOCALAPPDATA%\NoKVM\config.txt` in Notepad. It uses the same lines, with two differences:

- `self|17`: the input this PC is on
- `monitor|1`: your monitor's number from `nokvm check`, instead of `display`

Then run the install again to reload it. It keeps your settings.

Steps 4 to 6 have no single test command on Windows. Set your codes here, then try `nokvm to NAME`, `nokvm flip` and `nokvm usb`.

**Linux:** edit the top of `nokvm-linux.sh`, then run `bash nokvm-linux.sh install`:

```
MODEL="U2722DE"   # part of your monitor's name from: ddcutil detect
AIR=0x1b          # the other computer's input
NUC=0x11          # this computer's input
SPLIT=0x24        # side by side
USB=0xff00        # USB switch
```

On other brands, set `SPLIT=""` and `USB=""`. This stops the script sending Dell-only codes. The `1` and `3` shortcuts still work.

## Step 8: Check everything

1. Run `nokvm check`.
2. Switch to each computer and back.
3. Try side by side, then flip.
4. Try moving the keyboard and mouse.

## Got it working?

Open an issue with your **monitor model, firmware version and codes**, so others can use them. Leave out your service tag or serial number. `ddcutil detect` prints the serial, so remove it before pasting.

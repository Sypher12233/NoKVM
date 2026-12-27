#!/bin/bash
# nokvm for the NUC (Ubuntu, GNOME). Controls the Dell U2722DE over HDMI
# with ddcutil, using the same key shortcuts as the MacBook version.
#
#   bash nokvm-linux.sh install      run as your normal user, not with sudo

# Tested on a Dell U2722DE. Codes vary by model and maker: see OTHER-MONITORS.md.
# Write codes in lower case with two digits, such as 0x0f.
MODEL="U2722DE" # part of the monitor's name in: ddcutil detect
AIR=0x1b        # the Mac's input: USB-C
NUC=0x11        # this computer's input: HDMI 1
SPLIT=0x24      # side by side, 50/50. Dell only: use "" on other brands
USB=0xff00      # move keyboard and mouse. Dell only: use "" on other brands

PAUSE="${NOKVM_PAUSE:-0.4}"   # seconds between checks and retries
TRIES=10

SELF="$HOME/.local/share/nokvm/nokvm"
LAST="$HOME/.local/share/nokvm/last"
BUS="$HOME/.local/share/nokvm/bus"
RULE=/etc/udev/rules.d/60-nokvm-i2c.rules
SCHEMA=org.gnome.settings-daemon.plugins.media-keys
KEYPATH=/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings

die() {
  echo "nokvm: $*" >&2
  [ -t 2 ] || notify-send "NoKVM" "$*" 2>/dev/null
  exit 1
}

# ---------- monitor ----------

# Looking for the monitor is slow, so remember which connection it is on.
ddc() {
  local bus out
  bus=$(cat "$BUS" 2>/dev/null)
  if [ -n "$bus" ]; then
    out=$(ddcutil --bus "$bus" "$@" 2>&1) && { echo "$out"; return 0; }
  fi
  ddcutil "$@"
}

find_bus() {
  ddcutil detect --brief 2>/dev/null |
    awk -v m="$MODEL" '/^[^ ]/ { ok = /^Display/ } ok && /I2C bus/ { b = $NF } ok && /Monitor:/ && index($0, m) { sub(".*-", "", b); print b; exit }' >"$BUS"
}

put() { # register, value
  local out try=1
  while :; do
    out=$(ddc --noverify setvcp "$1" "$2" 2>&1) && return 0
    [ "$try" -ge "$TRIES" ] && break
    try=$((try + 1)); sleep "$PAUSE"
  done
  die "the monitor did not accept the command. Run: nokvm check. Detail: $out"
}

# Low byte of a register, such as x1b. Empty when there is no reply.
get() { ddc --brief getvcp "$1" 2>/dev/null | sed -n 's/^VCP .* \(x[0-9a-fA-F][0-9a-fA-F]\)$/\1/p'; }

# Wait until the monitor reports the new value, up to a few checks.
settle() { # register, wanted value
  local i
  for i in 1 2 3; do
    sleep "$PAUSE"
    [ "0$(get "$1")" = "$2" ] && return 0
  done
  return 1
}

to() {
  if [ -n "$SPLIT" ] && [ "$(get E9)" != "x00" ]; then put E9 0x00; settle E9 0x00; fi
  [ "0$(get 60)" = "$1" ] || put 60 "$1"
}

split() { # left, right
  if [ "0$(get 60)" != "$1" ]; then put 60 "$1"; settle 60 "$1"; fi
  ddc --noverify setvcp E8 "$2" >/dev/null 2>&1   # early, so the split opens on the right device
  sleep "$PAUSE"
  put E9 "$SPLIT"; settle E9 "$SPLIT"
  put E8 "$2"                                     # again: some Dells reset it on entering split
  echo "$1" >"$LAST"
}

# Side by side, or swap the sides when it is already on.
flip() {
  local v left right=$NUC
  left=$(cat "$LAST" 2>/dev/null)
  v=$(get E9)
  if [ -z "$v" ] || [ "$v" = "x00" ]; then
    if [ "$left" = "$NUC" ]; then right=$AIR; else left=$AIR; fi
    split "$left" "$right"
    return
  fi
  case "0$(get 60)" in                      # the main input is the left side
    "$AIR") left=$NUC ;;
    "$NUC") left=$AIR ;;
    *) if [ "$left" = "$NUC" ]; then left=$AIR; else left=$NUC; fi ;;
  esac
  [ "$left" = "$NUC" ] && right=$AIR
  # Quick way: swap without leaving split. Check it, else rebuild the split.
  put 60 "$left"; settle 60 "$left"
  put E8 "$right"; sleep "$PAUSE"
  if [ "0$(get 60)" = "$left" ] && [ "0$(get E8)" = "$right" ]; then echo "$left" >"$LAST"; return; fi
  put E9 0x00; settle E9 0x00
  split "$left" "$right"
}

# One command at a time, so a double press cannot scramble the order.
lock() {
  local d="${TMPDIR:-/tmp}/nokvm-$(id -u).lock"
  find "$d" -maxdepth 0 -mmin +1 -exec rmdir {} \; 2>/dev/null
  mkdir "$d" 2>/dev/null || exit 0
  trap 'rmdir "'"$d"'" 2>/dev/null' EXIT
}

check() {
  command -v ddcutil >/dev/null || die "ddcutil is missing. Run the install again."
  if ddcutil --brief getvcp 60 >/dev/null 2>&1; then
    echo "OK: the NUC can control the monitor."
  else
    echo "The NUC cannot reach the monitor yet. Details:"
    ddcutil detect 2>&1 | sed 's/^/  /'
    return 1
  fi
}

# ---------- shortcuts ----------

# Prints the current shortcut list without ours, as: 'a', 'b'
other_keys() {
  gsettings get "$SCHEMA" custom-keybindings | tr -d '[]' | sed 's/^@as *//' |
    tr ',' '\n' | sed 's/^ *//; s/ *$//' | grep -v '^$' | grep -v '/nokvm-' | paste -sd, -
}

add_key() { # id, label, command, key
  local p="$KEYPATH/nokvm-$1/"
  gsettings set "$SCHEMA.custom-keybinding:$p" name "$2" &&
    gsettings set "$SCHEMA.custom-keybinding:$p" command "$SELF $3" &&
    gsettings set "$SCHEMA.custom-keybinding:$p" binding "<Super><Control><Alt>$4" ||
    die "could not add the shortcut '$2'"
}

install_keys() {
  local list id
  list=$(other_keys)
  add_key air    "NoKVM: MacBook Air"        air    1
  add_key nuc    "NoKVM: NUC"                nuc    3
  add_key single "NoKVM: exit side by side"  single 0
  add_key split  "NoKVM: side by side, flip" flip   s
  add_key usb    "NoKVM: switch keyboard"    usb    k
  for id in air nuc single split usb; do list="${list:+$list,}'$KEYPATH/nokvm-$id/'"; done
  gsettings set "$SCHEMA" custom-keybindings "[$list]" || die "could not save the shortcuts"
  gsettings get "$SCHEMA" custom-keybindings | grep -q nokvm-air ||
    die "the shortcuts were not saved. Run this in a terminal on the NUC's own desktop."
}

# ---------- install / uninstall ----------

not_root() { [ "$(id -u)" -ne 0 ] || die "run this as your normal user, without sudo"; }

install_all() {
  not_root
  gsettings list-keys "$SCHEMA" >/dev/null 2>&1 || die "this needs the GNOME desktop. Run it in a terminal on the NUC's own screen."
  if ! command -v ddcutil >/dev/null; then
    { sudo apt-get update && sudo apt-get install -y ddcutil; } || die "could not install ddcutil"
  fi
  # Let whoever is logged in at the screen talk to the monitor, without sudo.
  echo i2c-dev | sudo tee /etc/modules-load.d/nokvm.conf >/dev/null &&
    echo 'SUBSYSTEM=="i2c-dev", KERNEL=="i2c-[0-9]*", ATTRS{class}=="0x030000", TAG+="uaccess"' |
      sudo tee "$RULE" >/dev/null || die "could not set up monitor access"
  sudo modprobe i2c-dev
  sudo udevadm control --reload
  sudo udevadm trigger --subsystem-match=i2c-dev
  sudo udevadm settle

  mkdir -p "$(dirname "$SELF")" "$HOME/.local/bin"
  [ "$(readlink -f "$0")" = "$(readlink -f "$SELF")" ] || cp "$0" "$SELF" || die "could not copy the script"
  chmod +x "$SELF"
  ln -sf "$SELF" "$HOME/.local/bin/nokvm"
  install_keys
  find_bus
  echo
  check || echo "Restart the NUC, then run: $SELF check"
  usage
}

uninstall_all() {
  not_root
  local id
  gsettings set "$SCHEMA" custom-keybindings "[$(other_keys)]"
  for id in air nuc single split usb; do
    gsettings reset-recursively "$SCHEMA.custom-keybinding:$KEYPATH/nokvm-$id/"
  done
  sudo rm -f "$RULE" /etc/modules-load.d/nokvm.conf
  rm -f "$SELF" "$LAST" "$BUS" "$HOME/.local/bin/nokvm"
  echo "Removed. ddcutil stays (sudo apt remove ddcutil)."
}

usage() {
  cat <<EOF
Shortcuts (hold Ctrl + Alt + Windows/Cmd):
  1   MacBook Air, full screen
  3   NUC, full screen
  S   both side by side, press again to flip
  0   exit side by side
  K   switch keyboard and mouse (side by side only)
Commands: nokvm air | nuc | flip | single | usb | check | uninstall
EOF
}

case "$1" in air|nuc|flip|split|single|usb) lock ;; esac
case "$1" in
  flip|split|single) [ -n "$SPLIT" ] || die "side by side is turned off for this monitor" ;;
  usb)               [ -n "$USB" ]   || die "the USB switch is turned off for this monitor" ;;
esac
case "$1" in
  air)       to "$AIR" ;;
  nuc)       to "$NUC" ;;
  flip|split) flip ;;
  single)    put E9 0x00 ;;
  usb)       put E7 "$USB" ;;
  check)     check ;;
  install)   install_all ;;
  uninstall) uninstall_all ;;
  *)         usage ;;
esac

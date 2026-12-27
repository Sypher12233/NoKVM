#!/bin/bash
# nokvm: control a Dell monitor's inputs from an Apple Silicon Mac.
# Tested on a Dell U2722DE. Codes vary by model and maker: see OTHER-MONITORS.md.
# Sends DDC/CI commands over the video cable, using m1ddc.
#
#   bash nokvm-mac.sh install     install everything, then name your inputs
#   nokvm                     show status and commands

APP_DIR="$HOME/.local/share/nokvm"
SELF="$APP_DIR/nokvm"
CONF_DIR="$HOME/.config/nokvm"
CONF="$CONF_DIR/config"
PLUGIN_NAME="nokvm.10m.sh"
PAUSE="${NOKVM_PAUSE:-0.4}"  # seconds between checks and retries
TRIES=30                         # attempts per command

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

die() {
  echo "nokvm: $*" >&2
  # From the menu bar there is no terminal, so show a notification as well.
  if [ -n "$NOKVM_MENU" ]; then
    osascript -e 'on run a' -e 'display notification (item 1 of a) with title "NoKVM"' \
      -e 'end run' "$*" >/dev/null 2>&1
  fi
  exit 1
}

# ---------- config: lines of "input|code|name" or "key|value" ----------

conf_get() { [ -f "$CONF" ] && awk -F'|' -v k="$1" '$1 == k { print $2; exit }' "$CONF"; }
inputs()   { [ -f "$CONF" ] && awk -F'|' '$1 == "input" { print $2 "|" $3 }' "$CONF"; }

# Codes that vary by monitor. Defaults suit the Dell U2722DE. To change one,
# add a line such as "split_code|36" to the config. See OTHER-MONITORS.md.
split_code() { local v; v=$(conf_get split_code); echo "${v:-36}"; }
usb_code()   { local v; v=$(conf_get usb_code);   echo "${v:-65280}"; }

port_name() {
  case "$1" in
    15) echo "DisplayPort 1" ;;
    16) echo "DisplayPort 2" ;;
    17) echo "HDMI 1" ;;
    18) echo "HDMI 2" ;;
    27) echo "USB-C" ;;
    *)  echo "input $1" ;;
  esac
}

# Name (any case) or raw code -> code
resolve() {
  local want code name
  [ -n "$1" ] || die "say which device"
  want=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
  while IFS='|' read -r code name; do
    if [ "$(printf '%s' "$name" | tr '[:upper:]' '[:lower:]')" = "$want" ]; then
      echo "$code"; return 0
    fi
  done <<EOF
$(inputs)
EOF
  case "$1" in
    *[!0-9]*) die "no device called '$1'. Run: nokvm setup" ;;
    *) echo "$1" ;;
  esac
}

# ---------- monitor ----------

need_m1ddc() { command -v m1ddc >/dev/null 2>&1 || die "m1ddc is missing. Run: brew install m1ddc"; }

# Number of the Dell in m1ddc's list. Empty when it is not listed, and then
# m1ddc falls back to its default external display.
display_number() {
  local fixed
  fixed=$(conf_get display)
  if [ -n "$fixed" ]; then echo "$fixed"; return; fi
  m1ddc display list 2>/dev/null | grep -i 'dell' | head -1 |
    sed -n 's/^[^0-9]*\([0-9][0-9]*\).*/\1/p'
}

ddc() {
  local n
  need_m1ddc
  n=$(display_number)
  if [ -n "$n" ]; then m1ddc display "$n" "$@" 2>&1; else m1ddc "$@" 2>&1; fi
}

# Entering or leaving split screen makes macOS drop the monitor for a few
# seconds, so keep trying before giving up.
ddc_set() {
  local out try=1
  while :; do
    out=$(ddc set "$1" "$2") && return 0
    [ "$try" -ge "$TRIES" ] && break
    try=$((try + 1)); sleep "$PAUSE"
  done
  case "$out" in
    *"suitable external display"*|*"does not exist"*)
      die "the Mac cannot see the monitor right now (sending '$1'). Is it showing on the monitor over USB-C?" ;;
  esac
  die "the monitor did not accept '$1'. Check DDC/CI is On in the monitor's menu (Others). Detail: $out"
}

# Wait until the monitor reports the new value, instead of a fixed pause.
# Gives up quietly after a few checks: not every value can be read back.
settle() { # control, wanted value
  local i v
  for i in 1 2 3 4 5; do
    sleep "$PAUSE"
    v=$(ddc get "$1")
    case "$v" in ''|*[!0-9]*) continue ;; esac
    [ $((v & 255)) -eq "$2" ] && return 0
  done
  return 1
}

# on / off / unknown
split_state() {
  local v
  v=$(ddc get pbp)
  case "$v" in ''|*[!0-9]*) echo unknown ;; *) [ $((v & 255)) -eq 0 ] && echo off || echo on ;; esac
}

# Some Dells answer 3855 (0x0F0F) for 15, so keep the low byte only.
current_input() {
  local v
  v=$(ddc get input) || return 1
  case "$v" in ''|*[!0-9]*) return 1 ;; esac
  echo $((v & 255))
}

# yes / no / unknown
supports() {
  local v
  v=$(ddc get "$1")
  case "$v" in
    *[Uu]nsupported*) echo no ;;
    ''|*[!0-9]*) echo unknown ;;
    *) echo yes ;;
  esac
}

cmd_to() {
  local code
  code=$(resolve "$1") || exit 1
  if [ "$(conf_get split)" != "no" ] && [ "$(split_state)" != "off" ]; then
    ddc set pbp 0 >/dev/null; settle pbp 0
  fi
  [ "$(current_input)" = "$code" ] || ddc_set input "$code"
}

cmd_split() {
  local left right
  left=$(resolve "$1") || exit 1
  right=$(resolve "$2") || exit 1
  [ "$left" != "$right" ] || die "pick two different devices"
  [ "$(conf_get split)" != "no" ] || die "this monitor reported no split-screen (PBP) support"
  if [ "$(current_input)" != "$left" ]; then ddc_set input "$left"; settle input "$left"; fi
  ddc set pbp-input "$right" >/dev/null    # early, so the split opens on the right device
  sleep "$PAUSE"
  ddc_set pbp "$(split_code)"; settle pbp $(( $(split_code) & 255 ))
  ddc_set pbp-input "$right"               # again: some Dells reset it on entering split
  echo "$left $right" >"$CONF_DIR/last"
}

# One command at a time, so a double press cannot scramble the order.
lock() {
  local d="${TMPDIR:-/tmp}/nokvm-$(id -u).lock"
  find "$d" -maxdepth 0 -mmin +1 -exec rmdir {} \; 2>/dev/null
  mkdir "$d" 2>/dev/null || exit 0
  trap 'rmdir "'"$d"'" 2>/dev/null' EXIT
}

# Left and right codes as the monitor reports them. Fails if unclear.
read_sides() {
  local l r
  l=$(current_input) || return 1
  r=$(ddc get pbp-input) || return 1
  case "$r" in ''|*[!0-9]*) return 1 ;; esac
  r=$((r & 31))
  [ "$l" != "$r" ] && inputs | grep -q "^$l|" && inputs | grep -q "^$r|" && echo "$l $r"
}

# Pair to show when nothing is known yet: last used, else USB-C + HDMI 1, else
# the first two named devices.
default_sides() {
  if [ -s "$CONF_DIR/last" ]; then cat "$CONF_DIR/last"; return; fi
  if inputs | grep -q '^27|' && inputs | grep -q '^17|'; then echo "27 17"; return; fi
  inputs | head -2 | cut -d'|' -f1 | paste -sd' ' -
}

# Side by side, or swap the sides when it is already on.
cmd_flip() {
  local sides l r
  if [ "$(split_state)" != "on" ]; then
    sides=$(default_sides)
    l=${sides% *}; r=${sides#* }
  else
    sides=$(read_sides) || sides=$(default_sides)
    l=${sides#* }; r=${sides% *}
    # Quick way: swap without leaving split. Check it, else rebuild the split.
    ddc_set input "$l"; settle input "$l"
    ddc_set pbp-input "$r"; sleep "$PAUSE"
    if [ "$(read_sides)" = "$l $r" ]; then echo "$l $r" >"$CONF_DIR/last"; return; fi
    ddc_set pbp 0; settle pbp 0
  fi
  cmd_split "$l" "$r"
}

cmd_single() { ddc_set pbp 0; }
cmd_usb()    { ddc_set kvm "$(usb_code)"; }

cmd_check() {
  need_m1ddc
  echo "Displays:"; m1ddc display list | sed 's/^/  /'
  local cur
  if cur=$(current_input); then
    echo "Input now:     $(port_name "$cur") ($cur)"
  else
    echo "Input now:     no reply. Turn on DDC/CI in the monitor's menu (Others),"
    echo "               and avoid docks or adapters that block DDC."
  fi
  echo "Split screen:  $(supports pbp)"
  echo "USB switching: $(supports kvm)"
  echo "(A 'yes' means the monitor answered. Try the feature to be sure.)"
}

# ---------- setup ----------

cmd_setup() {
  need_m1ddc
  mkdir -p "$CONF_DIR" || die "cannot create $CONF_DIR"
  local tmp code name count=0 keep=""
  [ -f "$CONF" ] && keep=$(grep -E '^(display|split_code|usb_code)\|' "$CONF")
  tmp=$(mktemp) || die "cannot create a temporary file"
  cmd_check
  echo
  echo "Name the device on each port (e.g. Mac, Windows, Ubuntu). Enter = not used."
  for code in 27 15 16 17 18; do
    printf '  %-14s ' "$(port_name "$code"):"
    read -r name || name=""
    name=$(printf '%s' "$name" | tr -cd '[:alnum:] _.-' | sed 's/^ *//; s/ *$//')
    [ -n "$name" ] || continue
    if grep -qi "|$name\$" "$tmp"; then
      echo "    '$name' is already used, so this one is '$name 2'"; name="$name 2"
    fi
    echo "input|$code|$name" >>"$tmp"; count=$((count + 1))
  done
  if [ "$count" -eq 0 ]; then rm -f "$tmp"; die "no devices named, nothing saved"; fi
  echo "split|$(supports pbp)" >>"$tmp"
  echo "usb|$(supports kvm)" >>"$tmp"
  [ -n "$keep" ] && echo "$keep" >>"$tmp"
  mv "$tmp" "$CONF"; rm -f "$CONF_DIR/last"
  echo "Saved. Change it any time with: nokvm setup"
}

# ---------- SwiftBar menu ----------

item() { # text, extra params, command args...
  local text="$1" extra="$2" i=1 line a
  shift 2
  line="$text | bash=\"$SELF\""
  for a in menu-run "$@"; do line="$line param$i=\"$a\""; i=$((i + 1)); done
  echo "$line terminal=false refresh=true $extra"
}

cmd_menu() {
  local cur="" code name n=1 mark c2 n2
  echo "| sfimage=display.2"
  echo "---"
  if ! command -v m1ddc >/dev/null 2>&1; then echo "m1ddc is missing: brew install m1ddc"; return; fi
  if [ -z "$(inputs)" ]; then echo "Run in Terminal: nokvm setup"; return; fi
  cur=$(current_input) || cur=""
  echo "Full screen | size=11"
  while IFS='|' read -r code name; do
    mark=""; [ "$code" = "$cur" ] && mark="checked=true"
    item "$name" "shortcut=CMD+CTRL+OPTION+$n $mark" to "$code"
    n=$((n + 1))
  done <<EOF
$(inputs)
EOF
  if [ "$(conf_get split)" != "no" ]; then
    echo "---"
    item "Side by side / flip" "shortcut=CMD+CTRL+OPTION+S" flip
    echo "Choose sides"
    while IFS='|' read -r code name; do
      while IFS='|' read -r c2 n2; do
        [ "$code" = "$c2" ] || item "--$name + $n2" "" split "$code" "$c2"
      done <<EOF
$(inputs)
EOF
    done <<EOF
$(inputs)
EOF
    item "Exit side by side" "shortcut=CMD+CTRL+OPTION+0" single
  fi
  if [ "$(conf_get usb)" != "no" ]; then
    echo "---"
    item "Switch keyboard and mouse (USB)" "shortcut=CMD+CTRL+OPTION+K" usb
  fi
  echo "---"
  echo "Refresh | refresh=true"
}

# ---------- install / uninstall ----------

plugin_dir() { defaults read com.ameba.SwiftBar PluginDirectory 2>/dev/null; }

cmd_install() {
  [ "$(uname -s)" = "Darwin" ] && [ "$(uname -m)" = "arm64" ] || die "needs an Apple Silicon Mac"
  command -v brew >/dev/null 2>&1 || die "Homebrew is missing. Get it from https://brew.sh"
  local dir src
  src="$0"
  command -v m1ddc >/dev/null 2>&1 || brew install m1ddc || die "could not install m1ddc"
  [ -d /Applications/SwiftBar.app ] || [ -d "$HOME/Applications/SwiftBar.app" ] ||
    brew install --cask swiftbar || die "could not install SwiftBar"

  mkdir -p "$APP_DIR" || die "cannot create $APP_DIR"
  if [ "$src" != "$SELF" ]; then cp "$src" "$SELF" || die "could not copy the script"; fi
  chmod +x "$SELF"
  ln -sf "$SELF" "$(brew --prefix)/bin/nokvm"

  dir=$(plugin_dir)
  if [ -z "$dir" ]; then
    dir="$HOME/.config/swiftbar"
    defaults write com.ameba.SwiftBar PluginDirectory "$dir"
  fi
  dir="${dir/#\~/$HOME}"
  mkdir -p "$dir" || die "cannot create $dir"
  printf '#!/bin/bash\nexec "%s" menu\n' "$SELF" >"$dir/$PLUGIN_NAME"
  chmod +x "$dir/$PLUGIN_NAME"

  if [ -n "$(inputs)" ]; then echo "Keeping your device names. Change them with: nokvm setup"
  else cmd_setup; fi
  open -a SwiftBar
  open -g "swiftbar://refreshallplugins" 2>/dev/null
  echo "Done. Look for the display icon in the menu bar."
}

cmd_uninstall() {
  local dir
  dir=$(plugin_dir); dir="${dir/#\~/$HOME}"
  [ -n "$dir" ] && rm -f "$dir/$PLUGIN_NAME"
  command -v brew >/dev/null 2>&1 && rm -f "$(brew --prefix)/bin/nokvm"
  rm -f "$SELF" "$CONF" "$CONF_DIR/last"
  echo "Removed. m1ddc and SwiftBar stay (brew uninstall m1ddc swiftbar)."
}

usage() {
  cat <<EOF
nokvm to NAME            show one device full screen
nokvm split LEFT RIGHT   show two devices side by side
nokvm flip               side by side, or swap the sides if already on
nokvm single             leave side by side
nokvm usb                switch the monitor's USB ports to the other device
nokvm check              what this monitor supports
nokvm setup              name your inputs
nokvm uninstall          remove it

Devices:
EOF
  inputs | while IFS='|' read -r c n; do echo "  $n ($(port_name "$c"))"; done
}

if [ "$1" = "menu-run" ]; then NOKVM_MENU=1; shift; fi
case "$1" in to|split|flip|single|usb) lock ;; esac
case "$1" in
  install)   cmd_install ;;
  setup)     cmd_setup ;;
  check)     cmd_check ;;
  to)        cmd_to "$2" ;;
  split)     cmd_split "$2" "$3" ;;
  flip)      cmd_flip ;;
  single)    cmd_single ;;
  usb)       cmd_usb ;;
  menu)      cmd_menu ;;
  uninstall) cmd_uninstall ;;
  ''|help|-h|--help) usage ;;
  *) usage; exit 1 ;;
esac

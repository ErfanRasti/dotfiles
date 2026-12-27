#!/usr/bin/env bash

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
modi_script="$0 --modi"

# Import Current Theme
. "$script_dir/shared/theme.sh"

# The ScreenPad (the display in the touchpad) is on: add the sync and screen tiles.
# The file is kept by umbriel/scripts/toggle_screenpad.sh.
[ -e "$XDG_RUNTIME_DIR/screenpad" ] && pad=1

run_rofi_modi() {
  # Noctalia's own setting, so its brightness keys and settings window follow it too.
  sync_key=brightness.sync_all_monitors
  dev=${ROFI_DATA:-intel_backlight} # the screen this menu shows
  if [ "$ROFI_INFO" = screen ]; then
    [ "$dev" = intel_backlight ] && dev=asus_screenpad || dev=intel_backlight
  fi
  IFS=, read -r _ _ _ level _ < <(brightnessctl -m -d "$dev")
  level=${level%\%}
  [ "$pad" ] && sync=$(noctalia msg config-get $sync_key 2>/dev/null)

  # https://man.archlinux.org/man/rofi-script.5.en
  case "$ROFI_INFO" in
  down) new=$((level - 5)) ;;
  up) new=$((level + 5)) ;;
  preset) new=25 ;;
  sync)
    [ "$sync" = true ] && to=false || to=true
    # Synced: also bring the other screen to this one's level now.
    noctalia msg config-set $sync_key $to >/dev/null 2>&1 && sync=$to new=$level
    ;;
  settings) XDG_CURRENT_DESKTOP=GNOME gnome-control-center display >/dev/null 2>&1 & ;;
  esac

  if [ "$new" ]; then
    level=$((new < 1 ? 1 : new > 100 ? 100 : new)) # 0 can turn a panel black
    [ "$sync" = true ] && devs=(intel_backlight asus_screenpad) || devs=("$dev")
    for d in "${devs[@]}"; do brightnessctl -q -d "$d" s "$level%"; done
  fi

  if ((level < 30)); then
    name="Low"
  elif ((level < 50)); then
    name="Optimal"
  elif ((level < 70)); then
    name="High"
  else
    name="Peak"
  fi

  mesg="Device: $dev, Level: $name"
  if [ "$pad" ]; then
    [ "$dev" = asus_screenpad ] && screen=ScreenPad icon=󰓶 on_pad=true || screen=Laptop icon=󰌢 on_pad=false
    [ "$sync" = true ] && state=On || state=Off
    mesg="Screen: $screen, Level: $name, Sync: $state"
  fi

  printf '\0prompt\x1f%s\n' "$level%"
  printf '\0message\x1f%s\n' "$mesg"
  printf '\0data\x1f%s\n' "$dev"
  printf '\0keep-selection\x1ftrue\n'
  printf '\0keep-filter\x1ftrue\n'

  # rows (a tinted tile is on)
  printf '%s\0info\x1f%s\n' 󱩎 down 󰛨 up 󱠂 preset
  [ "$pad" ] && printf '%s\0info\x1f%s\x1factive\x1f%s\n' 󰓦 sync "${sync:-false}" "$icon" screen "$on_pad"
  printf '%s\0info\x1f%s\n' 󱧣 settings
}

rofi_cmd() {
  list_col='4'
  list_row='1'
  win_width='550px'
  [ "$pad" ] && list_col='6' win_width='600px'

  rofi \
    -show brightness \
    -modi "brightness:${modi_script}" \
    -theme-str "window { width: $win_width; }" \
    -theme-str "listview { columns: $list_col; lines: $list_row; }" \
    -theme-str 'textbox-prompt-colon { str: ""; }' \
    -theme "${theme}"
}

if [[ -z "$1" ]]; then
  rofi_cmd
elif [[ "$1" == "--modi" ]]; then
  run_rofi_modi
else
  echo "Error: unknown argument '$1'" >&2
  exit 1
fi

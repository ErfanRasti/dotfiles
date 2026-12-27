#!/usr/bin/env bash
# Touchpad modes: touchpad only, touchpad + ScreenPad (the display in it), or both off.
#   touchpad.sh        switch to the next mode and show the menu for 2 s (touchpad key)
#   touchpad.sh menu   open or close the menu; pick a mode with 1-3, or the arrows (or h/l) and Enter
# "Both off" lasts until the next login at most: umbriel drops `config set` values then.

while pkill -x rofi; do # an open menu, or the previous press's popup
  [ "$1" = menu ] && exit
  sleep 0.05
done

. "$(dirname "$0")/shared/theme.sh"

modes=("󰟸 Touchpad" "󰓶 With ScreenPad" "󰤳 Both off")
[ -e /sys/class/backlight/asus_screenpad ] || modes=("${modes[0]}" "${modes[2]}")
off=$((${#modes[@]} - 1))

if [ "$(umbriel config get input.touchpad.enabled)" = false ]; then
  mode=$off
elif [ -e "$XDG_RUNTIME_DIR/screenpad" ]; then # kept by toggle_screenpad.sh
  mode=1
else
  mode=0
fi

set_mode() {
  [ "$1" != "$mode" ] || return
  local enabled=true pad=off
  if [ "$1" = "$off" ]; then enabled=false; elif [ "$1" = 1 ]; then pad=on; fi
  umbriel config set input.touchpad.enabled $enabled
  ~/.config/umbriel/scripts/toggle_screenpad.sh $pad &
  mode=$1
}

if [ "$1" != menu ]; then
  set_mode $(((mode + 1) % ${#modes[@]}))
  popup="timeout 2"
fi

# A tile: big glyph, name, number key. It takes 6 lines of plain text (-eh).
for i in "${!modes[@]}"; do
  tiles+="${tiles:+|}<span size='32pt'>${modes[i]%% *}</span>"$'\n'"${modes[i]#* }"$'\n'"<span size='small' alpha='60%'>$((i + 1))</span>"
done

pick=$(printf %s "$tiles" |
  $popup rofi -dmenu -markup-rows -sep '|' -eh 6 -format i -a $mode -selected-row $mode \
    -kb-select-1 1 -kb-select-2 2 -kb-select-3 3 \
    -theme "$type/touchpad.rasi" -theme-str "listview { columns: ${#modes[@]}; }") && set_mode "$pick"

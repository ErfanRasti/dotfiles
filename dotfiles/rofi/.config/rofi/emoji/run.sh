#!/usr/bin/env bash
# Pressing the bind again closes it (any open rofi).
pkill -x rofi && exit

style=~/.config/rofi/emoji/style.rasi

# rofi -modi emoji -show emoji -theme ${style} -emoji-format '{emoji}'
rofimoji --selector-args="-theme $style" --hidden-descriptions --action clipboard

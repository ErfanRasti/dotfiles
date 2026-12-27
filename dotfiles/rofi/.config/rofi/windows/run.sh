#!/usr/bin/env bash
# Pressing the bind again closes it (any open rofi).
pkill -x rofi && exit

style="$HOME/.config/rofi/windows/style.rasi"

## Run
rofi \
  -show window \
  -theme "$style"

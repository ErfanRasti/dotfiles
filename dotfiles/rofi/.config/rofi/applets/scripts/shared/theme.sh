#!/usr/bin/env bash

# Pressing an applet's bind again closes it (any open rofi). Not when rofi itself runs the
# applet for its rows, with --modi.
[ -z "$1" ] && pkill -x rofi && exit

## Current Theme
# shellcheck disable=SC2034  # Unused variables (intentionally exported for sourcing)
type="$HOME/.config/rofi/applets/styles"

style='style.rasi'
theme="$type/$style"

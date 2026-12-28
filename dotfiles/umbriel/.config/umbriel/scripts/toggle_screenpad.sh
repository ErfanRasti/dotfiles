#!/usr/bin/env bash
# Turns the ASUS ScreenPad (the display in the touchpad) on or off:
#   toggle_screenpad.sh <on|off>   run by rofi/applets/scripts/touchpad.sh
#   toggle_screenpad.sh restore    on again if it was on before suspend, hibernate, logout or
#                                  shutdown; run by swayidle_runner.sh and autostarts.toml
# It hangs off the NVIDIA GPU, which umbriel can't drive (nvidia_drm crashes). So umbriel
# renders a virtual output on the Intel GPU and screenpad-copy shows it on the panel.
# dgpu@ (nixos-config's host/modules/graphics) loads the driver, and stops the copy and unloads it again.
[ -e /sys/class/backlight/asus_screenpad ] || exit 0 # laptop without a ScreenPad
on=~/.local/state/screenpad # exists while the ScreenPad should be on, kept across reboots
if [ "$1" = off ]; then
  [ ! -e "$on" ] || { rm "$on" && systemctl start dgpu@screenpad-off; }
  exit
fi
[ "$1" = restore ] || touch "$on"
[ -e "$on" ] || exit 0
exec 9>"$XDG_RUNTIME_DIR/screenpad.lock"
flock 9 # a previous run may still be unloading the driver

if [ -e "$on" ] && systemctl start dgpu@screenpad-on; then
  umbriel output-create ScreenPad 1080x1920@60 # the panel's own mode, turned upright in outputs.toml
  screenpad-copy &
  # Power the panel once it has a signal (bl_power: 0 = on, dgpu@screenpad-off sets 4).
  while kill -0 $! && ! grep -q ^enabled /sys/class/drm/card?-HDMI-A-2/enabled; do sleep 0.1; done
  kill -0 $! || rm -f "$on" # the copy failed to start
  [ -e "$on" ] || kill $! # switched off while it was starting
  echo 0 >/sys/class/backlight/asus_screenpad/bl_power
  wait $!
  umbriel output-destroy ScreenPad
else
  rm -f "$on" # the driver failed to load
fi
systemctl start dgpu@screenpad-off || notify-send "ScreenPad" "NVIDIA driver still in use, the GPU stays awake"

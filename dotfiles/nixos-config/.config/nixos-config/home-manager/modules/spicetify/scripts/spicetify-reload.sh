# Paths must match spotify_path / prefs_path in config-xpui.ini
spotify="$HOME/.local/share/flatpak/app/com.spotify.Client/x86_64/stable/active/files/extra/share/spotify"
prefs="$HOME/.var/app/com.spotify.Client/config/spotify/prefs"

if [ ! -d "$spotify/Apps" ]; then
  echo "spicetify-reload: Spotify Flatpak isn't installed yet, skipping"
  exit 0
fi

if [ -f "$spotify/Apps/xpui.spa" ]; then
  # Stock Spotify (new system, or a Flatpak update swapped in fresh files):
  # first-time patch. spicetify reads Spotify's version from prefs, which Spotify
  # only writes when launched, so take it from Flatpak instead.
  version=$(flatpak info --user com.spotify.Client | sed -n 's/^ *Version: *//p')
  mkdir -p "$(dirname "$prefs")"
  touch "$prefs"
  sed -i '/^app\.last-launched-version=/d' "$prefs"
  echo "app.last-launched-version=\"$version\"" >>"$prefs"
  spicetify -q backup
fi

# A newer spicetify-cli won't `apply` over files preprocessed by the old one,
# so re-patch from the stock backup when another version made it
backup_with=$(sed -n 's/^with *= *//p' "$HOME/.config/spicetify/config-xpui.ini")
if [ -n "$backup_with" ] && [ "$backup_with" != "$(spicetify -v)" ]; then
  spicetify -q restore backup apply --no-restart
else
  # Not just `refresh`: only `apply` loads newly listed extensions (~0.1s either way)
  spicetify -q apply --no-restart
fi

ws=$(curl -sf "http://127.0.0.1:9222/json/list" |
  jq -r '[.[] | select(.type == "page")][0].webSocketDebuggerUrl // empty') || exit 0
[ -n "$ws" ] || exit 0
echo '{"id":1,"method":"Page.reload"}' | websocat -n1 "$ws" >/dev/null

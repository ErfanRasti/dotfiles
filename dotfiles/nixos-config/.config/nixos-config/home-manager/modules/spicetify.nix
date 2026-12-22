{
  pkgs,
  lib,
  inputs,
  ...
}:
let
  # Flake inputs, so `nix flake update` pulls their latest commits
  comfy = inputs.spicetify-comfy;
  adblock = inputs.spicetify-adblock;
  # nixpkgs' spicetify-cli doesn't install its bundled Extensions folder
  builtinExtensions = "${pkgs.spicetify-cli.src}/Extensions";

  # Upstream's user.css/theme.js are only loaders that fetch app.css (a render-blocking
  # @import) and theme.script.js from comfy-themes.github.io on every launch and reload,
  # so the pinned copies went unused. Ship those copies instead.
  # The script also polls window size in a requestAnimationFrame loop that never stops,
  # making Spotify build a frame on every vsync while visible. Check on resize instead,
  # which covers zooming (devicePixelRatio and innerWidth change together).
  # Its banners go into .under-main-view, which this Spotify no longer has: they never
  # showed, and waiting for it left an observer re-querying the page on every DOM change.
  comfyScript = pkgs.runCommand "comfy-theme.js" { } ''
    cp ${comfy}/Comfy/theme.script.js $out
    substituteInPlace $out \
      --replace-fail 'requestAnimationFrame(checkChanges);' "" \
      --replace-fail 'function checkChanges() {' \
        'window.addEventListener("resize", () => checkChanges()); function checkChanges() {' \
      --replace-fail '".under-main-view",' '"body",' \
      --replace-fail 'underMainView.appendChild(frame);' ""
    # Mirror #main's classes (Comfy's settings) onto <html> for comfyCss below
    cat >>$out <<'EOF'

    (function mirrorMainClasses() {
    	const main = document.getElementById("main");
    	if (!main) return setTimeout(mirrorMainClasses, 100);
    	const root = document.documentElement;
    	const sync = () => {
    		root.classList.remove(...[...root.classList].filter(c => c.startsWith("comfy-main-")));
    		root.classList.add(...[...main.classList].map(c => "comfy-main-" + c));
    	};
    	sync();
    	new MutationObserver(sync).observe(main, { attributes: true, attributeFilter: ["class"] });
    })();
    EOF
  '';

  # Comfy's app.css without its costly parts (see spicetify-comfy-slim.py: :has()
  # selectors, blur, animations, the always-animating progress bar), then my overrides.
  comfyCss =
    pkgs.runCommand "comfy-user.css"
      { nativeBuildInputs = [ (pkgs.python3.withPackages (p: [ p.tinycss2 ])) ]; }
      ''
        { python3 -I ${./spicetify-comfy-slim.py} ${comfy}/Comfy/app.css; echo; cat ${./spicetify-comfy.css}; } >$out
      '';

  # Applies the theme/extensions and reloads the open Spotify through its DevTools
  # port (see spotify-flags.conf) instead of restarting it. Run by the matugen/Noctalia
  # post_hook and by the spicetify-setup service below.
  spicetify-reload = pkgs.writeShellApplication {
    name = "spicetify-reload";
    runtimeInputs = with pkgs; [
      spicetify-cli
      flatpak
      curl
      jq
      websocat
    ];
    text = ''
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
    '';
  };

  spotifyFlags = pkgs.writeText "spotify-flags.conf" ''
    --remote-debugging-port=9222
    --enable-features=UseOzonePlatform
    --ozone-platform=wayland
    --enable-wayland-ime
  '';
in
{
  # Spotify itself is the user Flatpak (packages.nix), so spicetify can patch it.
  # Settings (spotify_path, theme, extensions) live in ~/.config/spicetify/config-xpui.ini.
  home.packages = [
    pkgs.spicetify-cli
    spicetify-reload
  ];

  # Patches a stock Spotify at login, on `home-manager switch`, and right after
  # nix-flatpak installs/updates Flatpaks (which can reset Spotify to stock)
  systemd.user.services.spicetify-setup = {
    Unit = {
      Description = "Patch a stock (new or updated) Spotify Flatpak with spicetify";
      After = [ "flatpak-managed-install.service" ];
    };
    Service = {
      Type = "oneshot";
      ExecStart = lib.getExe spicetify-reload;
    };
    Install.WantedBy = [
      "default.target"
      "flatpak-managed-install.service"
    ];
  };

  # Extra flags read by the Flatpak's own launcher, inside its sandbox. Copied rather
  # than linked: the sandbox can't see /nix/store, so a symlink gets the flags ignored.
  home.activation.spotifyFlags = lib.hm.dag.entryBetween [ "reloadSystemd" ] [ "linkGeneration" ] ''
    flags="$HOME/.var/app/com.spotify.Client/config/spotify-flags.conf"
    run rm -f "$flags"
    run install -Dm644 ${spotifyFlags} "$flags"
  '';

  # Only spicetify reads these, outside the sandbox, so store symlinks are fine here:
  # `apply`/`refresh` copies them into the Flatpak's own files (spotify_path).
  home.file = {
    # Comfy theme; color.ini is left out so matugen/Noctalia can write it.
    # spicetify only copies user.css, theme.js and assets/ into Spotify, so user.css =
    # Comfy's slimmed app.css + my overrides on top, and theme.js = its (patched) script.
    ".config/spicetify/Themes/Comfy/user.css".source = comfyCss;
    ".config/spicetify/Themes/Comfy/theme.js".source = comfyScript;
    ".config/spicetify/Themes/Comfy/assets".source = "${comfy}/Comfy/assets";

    ".config/spicetify/Extensions/fullAppDisplay.js".source = "${builtinExtensions}/fullAppDisplay.js";
    ".config/spicetify/Extensions/shuffle+.js".source = "${builtinExtensions}/shuffle+.js";
    ".config/spicetify/Extensions/keyboardShortcut.js".source =
      "${builtinExtensions}/keyboardShortcut.js";
    ".config/spicetify/Extensions/adblock.js".source = "${adblock}/adblock/adblock.js";
    ".config/spicetify/Extensions/coverExpand.js".source = ./spicetify-cover-expand.js;
    ".config/spicetify/Extensions/stripHoverHas.js".source = ./spicetify-strip-hover-has.js;
    ".config/spicetify/Extensions/hideNowPlaying.js".source = ./spicetify-hide-npv.js;
  };
}

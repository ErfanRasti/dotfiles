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
  comfyScript = pkgs.runCommand "comfy-theme.js" { } ''
    patch -o $out ${comfy}/Comfy/theme.script.js ${./patches/comfy-theme-script.patch}
    cat ${./theme/mirror-main-classes.js} >>$out
  '';

  # Comfy's app.css without its costly parts (see scripts/comfy-slim.py: :has()
  # selectors, blur, animations, the always-animating progress bar), then my overrides.
  comfyCss =
    pkgs.runCommand "comfy-user.css"
      { nativeBuildInputs = [ (pkgs.python3.withPackages (p: [ p.tinycss2 ])) ]; }
      ''
        { python3 -I ${./scripts/comfy-slim.py} ${comfy}/Comfy/app.css; echo; cat ${./theme/overrides.css}; } >$out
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
    text = builtins.readFile ./scripts/spicetify-reload.sh;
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
    ".config/spicetify/Extensions/coverExpand.js".source = ./extensions/cover-expand.js;
    ".config/spicetify/Extensions/stripHoverHas.js".source = ./extensions/strip-hover-has.js;
    ".config/spicetify/Extensions/hideNowPlaying.js".source = ./extensions/hide-now-playing.js;
  };
}

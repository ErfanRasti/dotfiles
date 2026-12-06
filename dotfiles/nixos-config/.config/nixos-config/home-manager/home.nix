{
  stateVersion,
  username,
  inputs,
  ...
}:
{
  imports = [
    ./modules
  ];

  home = {
    username = username;
    homeDirectory = "/home/${username}";
    stateVersion = stateVersion;
  };

  nixpkgs.overlays = [
    inputs.nix-matlab.overlay
    # nix-matlab's library list, minus gtk2 and the deprecated xorg names (see matlab-libs.nix).
    (final: prev: {
      matlab = prev.matlab.override {
        targetPkgs = import ./modules/matlab-libs.nix inputs;
      };
    })
    # Discord 1.0.171 dropped the legacy module updater, so the modules nixpkgs stages
    # into ~/.config/discord/<version>/modules are never loaded and startup dies with
    # "Cannot find module 'discord_desktop_core'". Point it at the store modules instead.
    # disableUpdater also makes the per-launch SKIP_*_UPDATE python script pointless.
    (final: prev: {
      discord = prev.discord.override {
        unwrappedDiscord = (prev.discord.override { disableUpdates = false; }).unwrappedDiscord.overrideAttrs (old: {
          postInstall = old.postInstall + ''
            f=$out/opt/Discord/resources/build_info.json
            ${prev.jq}/bin/jq --arg m $out/opt/Discord/modules '. + {disableUpdater: true, localModulesRoot: $m}' $f > $f.new
            mv $f.new $f
          '';
        });
      };
    })
  ];
}

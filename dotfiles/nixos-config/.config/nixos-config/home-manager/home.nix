{
  inputs,
  stateVersion,
  system,
  username,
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
    # Broken in unstable, so not in the binary cache and compiled locally: take the
    # prebuilt ones from the stable release. Remove a name once it builds in unstable.
    (_: _: {
      inherit (inputs.nixpkgs-stable.legacyPackages.${system})
        apostrophe
        codegraph # unstable's runs on Node.js 26, which it refuses to start on
        eartag
        fragments
        gnome-secrets
        graphify
        mission-center
        packet
        pywalfox-native
        television
        ;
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

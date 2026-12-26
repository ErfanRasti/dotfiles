# Plexo: downloads one file over several internet connections at once
# (https://github.com/anmolkapil/plexo). Not in nixpkgs, so this wraps upstream's AppImage.
# Usage: connect a second network (e.g. a phone with USB tethering), open Plexo, paste a link
# and tick the networks to use. Two links to the same router add no speed.
{ pkgs, inputs, ... }:

let
  pname = "plexo";
  release = builtins.match ".*version: ([^\n]+)\n.*AppImage\n +sha512: ([^\n]+)\n.*" (
    builtins.readFile inputs.plexo
  );
  version = builtins.elemAt release 0;
  src = pkgs.fetchurl {
    url = "https://github.com/anmolkapil/plexo/releases/download/v${version}/plexo-${version}-x86_64.AppImage";
    hash = "sha512-${builtins.elemAt release 1}";
  };
  contents = pkgs.appimageTools.extract { inherit pname version src; };
in
{
  home.packages = [
    (pkgs.appimageTools.wrapType2 {
      inherit pname version src;
      extraInstallCommands = ''
        install -Dm644 ${contents}/plexo.desktop -t $out/share/applications
        sed -i 's/^Exec=AppRun/Exec=plexo/' $out/share/applications/plexo.desktop
        cp -r ${contents}/usr/share/icons $out/share
      '';
    })
  ];
}

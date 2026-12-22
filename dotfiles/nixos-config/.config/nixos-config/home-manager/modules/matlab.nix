# MATLAB releases, each installed in ~/matlab/<release> (e.g. ~/matlab/r2026b).
# For every release in `releases` you get a `matlab-<release>` command and a
# "MATLAB <release>" desktop entry. `matlab` runs the newest one installed.
# `matlab-shell` is a bash in MATLAB's FHS env: run installers from it and pick
# ~/matlab/<release> as the install folder. It runs with no_new_privs, so sudo
# (and `nh os switch`) fail inside it: `exit` first.
#
# Licensing: a release installed with online licensing (licenses/license_info.xml
# says `onlinelicensing`) asks for a MathWorks sign-in on every start. If that
# sign-in doesn't finish, MATLAB exits with code 1 right after the welcome
# window, with no crash dump and no log. Sign in once from the terminal with
# `matlab-<release> -nodesktop` (it prompts for email and password), then start
# the desktop. A release activated with a license file skips the sign-in.
{
  pkgs,
  lib,
  config,
  inputs,
  ...
}:

let
  releases = [
    "R2024a"
    "R2026b"
  ];

  matlabEnv =
    name: runScript:
    pkgs.buildFHSEnv {
      inherit name runScript;
      # Since R2025, the installer and desktop link Qt6, which needs libfreetype.so.6.
      targetPkgs = pkgs: import ./matlab-libs.nix inputs pkgs ++ [ pkgs.freetype ];
      # MATLAB's Qt has no wayland plugin; with QT_QPA_PLATFORM=wayland its
      # windows crash (installer: "MATLABWindow ... exit code 262").
      profile = "export QT_QPA_PLATFORM=xcb";
    };

  id = release: "matlab-${lib.toLower release}";

  launcher =
    release:
    matlabEnv (id release) (
      # MATLAB starts the MathWorks Service Host on its own, and it stays running
      # after MATLAB exits: stop it once the last MATLAB is closed.
      pkgs.writeShellScript "${id release}-run" ''
        # Use NixOS' libstdc++ instead of MATLAB's older bundled one.
        env LD_PRELOAD=/lib/libstdc++.so LD_LIBRARY_PATH=/usr/lib/xorg/modules/dri/ \
          "${config.home.homeDirectory}/matlab/${lib.toLower release}/bin/matlab" "$@"
        rc=$?
        ${pkgs.procps}/bin/pgrep -u "$USER" -x MATLAB >/dev/null \
          || ${pkgs.procps}/bin/pkill -u "$USER" -f MathWorksServiceHost
        exit $rc
      ''
    );
in
{
  home.packages = map launcher releases ++ [
    (matlabEnv "matlab-shell" "bash")
    # newest release that is actually installed
    (pkgs.writeShellScriptBin "matlab" ''
      for r in ${lib.concatStringsSep " " (map lib.toLower (lib.reverseList releases))}; do
        [ -e "$HOME/matlab/$r/bin/matlab" ] && exec matlab-$r "$@"
      done
      echo "matlab: no release installed in ~/matlab" >&2; exit 1
    '')
  ];

  # MATLAB writes ~/.config/autostart/mathworks-service-host.desktop on every
  # start, so the Service Host would run from login. Mask the unit systemd
  # makes from that file; MATLAB still starts the Service Host when it opens.
  xdg.configFile."systemd/user/app-mathworks\\x2dservice\\x2dhost@autostart.service".source =
    config.lib.file.mkOutOfStoreSymlink "/dev/null";

  xdg.desktopEntries = lib.listToAttrs (
    map (
      release:
      lib.nameValuePair (id release) {
        name = "MATLAB ${release}";
        # -desktop: start the GUI, not the terminal prompt
        exec = "${id release} -desktop %F";
        icon = "${inputs.nix-matlab}/icons/hicolor/256x256/matlab.png";
        # MATLAB's windows report app ID "MATLAB <release>"
        settings.StartupWMClass = "MATLAB ${release}";
        categories = [
          "Development"
          "Science"
        ];
        mimeType = [ "text/x-matlab" ];
      }
    ) releases
  );
}

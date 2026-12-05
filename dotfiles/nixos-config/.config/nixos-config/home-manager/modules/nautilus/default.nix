# Nautilus wrapped with exactly the extensions below, so others installed on the system
# (e.g. gnome-terminal's "Open in Terminal") stay out of it. Its theming and folder setup
# is the dotfiles' ~/.local/share/nautilus-python/extensions/theme.py.
{
  pkgs,
  lib,
  inputs,
  ...
}:
let
  ext = pkgs.callPackage ./extensions.nix { inherit inputs; };

  # Compiled extensions (with properties pages from nautilus, papers and totem);
  # nautilus-python loads the Python ones.
  extensions = pkgs.buildEnv {
    name = "nautilus-extensions";
    paths = with pkgs; [
      nautilus
      papers
      totem
      nautilus-python
      ext.nautilus-checksums
      ext.nautilus-image-converter
      ext.nautilus-share
    ];
    pathsToLink = [ "/lib/nautilus/extensions-4" ];
  };

  # nautilus-python looks for these under $XDG_DATA_DIRS/nautilus-python/extensions.
  pythonExtensions = pkgs.buildEnv {
    name = "nautilus-python-extensions";
    paths = [
      ext.actions-for-nautilus
      ext.nautilus-admin
    ];
    pathsToLink = [ "/share/nautilus-python/extensions" ];
  };

  # Codecs for the audio/video properties page and thumbnails.
  gstPlugins = with pkgs.gst_all_1; [
    gst-plugins-good
    gst-plugins-bad
  ];

  # Keyboard shortcuts for the current folder. actions-for-nautilus' context-menu entries
  # can't have shortcuts, but Nautilus scripts can (via scripts-accels); these also show up
  # under Scripts in the right-click menu. Read once at startup: restart the nautilus service.
  folderScripts = {
    "Open in Kitty" = {
      key = "<Ctrl><Alt>t";
      command = ''kitty --directory "$dir"'';
    };
    "Open in Ghostty" = {
      key = "<Ctrl><Alt>g";
      command = ''ghostty --working-directory="$dir"'';
    };
    "Open in Ptyxis" = {
      key = "<Ctrl><Alt>p";
      command = ''ptyxis --tab -d "$dir"'';
    };
    "Open in Neovim" = {
      key = "<Ctrl><Alt>n";
      command = ''kitty --class nvim --directory "$dir" nvim .'';
    };
  };

  # Nautilus passes the folder as a URI; anything not on disk (trash://, network) gets ~.
  folderScript = command: ''
    #!${pkgs.runtimeShell}
    case $NAUTILUS_SCRIPT_CURRENT_URI in
      file://*) p=''${NAUTILUS_SCRIPT_CURRENT_URI#file://}; printf -v dir '%b' "''${p//%/\\x}" ;;
      *) dir=$HOME ;;
    esac
    exec ${command}
  '';

  # Wrap the binary-cached Nautilus instead of rebuilding it. Its D-Bus services are
  # rewritten too, so apps that open folders through D-Bus get this Nautilus as well.
  nautilusWrapped = pkgs.symlinkJoin {
    name = "nautilus-with-extensions-${pkgs.nautilus.version}";
    paths = [ pkgs.nautilus ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/nautilus \
        --set NAUTILUS_4_EXTENSION_DIR ${extensions}/lib/nautilus/extensions-4 \
        --prefix XDG_DATA_DIRS : ${pythonExtensions}/share \
        --prefix GST_PLUGIN_SYSTEM_PATH_1_0 : ${lib.makeSearchPath "lib/gstreamer-1.0" gstPlugins}

      for service in $out/share/dbus-1/services/*.service; do
        original=$(readlink -f "$service")
        rm "$service"
        substitute "$original" "$service" \
          --replace-fail ${pkgs.nautilus}/bin/nautilus $out/bin/nautilus
      done
    '';
  };
in
{
  home.packages = [
    nautilusWrapped
    pkgs.sushi # quick look (space)
    pkgs.packet # "Send with Packet"; nautilus-python finds its extension in the profile
  ];

  # Started at login and kept running (theme.py holds it), so `nautilus` only opens a
  # window. A cold start loads every extension and waits on the volume monitors, whose
  # probes of the rclone Google Drive mount could leave the window empty for 25-40 s.
  systemd.user.services.nautilus = {
    Unit = {
      Description = "Nautilus, kept running in the background";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
    };
    Service = {
      Environment = [ "XDG_CURRENT_DESKTOP=GNOME" ]; # as in the keybinds
      ExecStart = "${nautilusWrapped}/bin/nautilus --gapplication-service";
      KillMode = "process"; # restarting it leaves apps opened from it running
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  xdg.dataFile = lib.mapAttrs' (
    name: script:
    lib.nameValuePair "nautilus/scripts/${name}" {
      executable = true;
      text = folderScript script.command;
    }
  ) folderScripts;

  xdg.configFile."nautilus/scripts-accels".text = lib.concatLines (
    lib.mapAttrsToList (name: script: "${script.key} ${name}") folderScripts
  );

  # LocalSearch defaults to all of ~ (~1.8M files, CPU at 100 °C); index only
  # the XDG folders from user-dirs.dirs (kept fixed by user-dirs.conf).
  dconf.settings."org/freedesktop/tracker/miner/files".index-recursive-directories = [
    "&DESKTOP"
    "&DOCUMENTS"
    "&DOWNLOAD"
    "&MUSIC"
    "&PICTURES"
    "&VIDEOS"
  ];

  # nautilus-python also scans the profile's share/, so drop the extensions other packages
  # bring along (Ghostty's "Open in Ghostty", Collision's "Check Hashes", GSConnect's).
  home.extraProfileCommands = ''
    rm -f $out/share/nautilus-python/extensions/{ghostty,collision-extension,nautilus-gsconnect}.py
  '';
}

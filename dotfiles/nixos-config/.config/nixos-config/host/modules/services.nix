{ lib, pkgs, username, ... }: {
  # Enable the X11 windowing system.
  services.xserver.enable = false;

  # Enable the GNOME Desktop Environment.
  # services.displayManager.gdm.enable = true;
  services.displayManager.ly = {
    enable = true;
    settings = {
      animation = "matrix";
      battery_id = "BAT0";
      bigclock = "en";
      # Workaround: nixpkgs' ly module renamed tty -> x_vt but its systemd
      # unit still reads finalConfig.tty. Drop once upstream is fixed.
      tty = 1;
    };
  };
  services.desktopManager.gnome.enable = true;

  # Unlock the GNOME keyring with the login password when signing in through ly,
  # so apps that use the Secret Service (Claude Code, browsers, ...) don't prompt
  # for the keyring password on first use.
  services.gnome.gnome-keyring.enable = true;
  security.pam.services.ly.enableGnomeKeyring = true;

  services.gvfs.enable = true;

  # iPhone support: usbmuxd daemon handles pairing ("Trust This Computer"),
  # required for USB tethering (ipheth) and file access.
  services.usbmuxd.enable = true;
  environment.systemPackages = with pkgs; [
    libimobiledevice # idevicepair, ideviceinfo, ...
    ifuse # mount iPhone filesystem
  ];

  # Configure keymap in X11
  # services.xserver.xkb.layout = "us";
  # services.xserver.xkb.options = "eurosign:e,caps:escape";

  # Enable CUPS to print documents.
  services.printing.enable = true;

  # GNOME
  services.gnome.gnome-online-accounts.enable = true;

  services.nordvpn.enable = true;
  users.users.${username}.extraGroups = [ "nordvpn" ];
  # On demand only: nordvpnd is socket-activated by the CLI/GUI, no tray helper at login.
  systemd.services.nordvpnd.wantedBy = lib.mkForce [ ];
  systemd.user.services.norduserd.wantedBy = lib.mkForce [ ];
  # The socket unit creates /run/nordvpn as root:root, so the group can't reach the
  # socket until nordvpnd runs. Own it from boot and keep it when the daemon stops.
  systemd.tmpfiles.rules = [ "d /run/nordvpn 0750 nordvpn nordvpn -" ];
  systemd.services.nordvpnd.serviceConfig.RuntimeDirectoryPreserve = "yes";

}

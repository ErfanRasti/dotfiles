{ config, pkgs, ... }:
let
  # IR face cameras stream greyscale, webcams colour: udev links the IR one (if any) to
  # /dev/ir-camera for howdy. Without it the scans below exit, and sudo/polkit skip howdy
  # (no face model) or fall back to the password.
  irCamera = "ir-camera";
  isIrCamera = pkgs.writeShellScript "is-ir-camera" ''
    ${pkgs.v4l-utils}/bin/v4l2-ctl -d "$1" --list-formats | ${pkgs.gnugrep}/bin/grep -qE "'(GREY|Y8I |Y1[026] )'"
  '';

  # Face scan in the background, unlocking through logind on a match (Noctalia listens
  # to logind's Unlock). It returns at once, so the password field stays usable while
  # the camera works. Only scans while the session is locked, at most 3 tries, one
  # instance at a time. Started by the lockscreen's `login` PAM stack on a failed or
  # empty password, and by swayidle after resume.
  howdyBackgroundUnlock = pkgs.writeShellScriptBin "howdy-background-unlock" ''
    [ -e /dev/${irCamera} ] || exit 0
    user="''${PAM_USER:-$(${pkgs.coreutils}/bin/id -un)}"
    uid=$(${pkgs.coreutils}/bin/id -u "$user" 2>/dev/null) || exit 0
    [ "$(${pkgs.coreutils}/bin/id -u)" = "$uid" ] || exit 0 # only for your own session
    session=$(${pkgs.systemd}/bin/loginctl show-user "$user" -p Display --value 2>/dev/null)
    [ -n "$session" ] || exit 0
    ${pkgs.util-linux}/bin/setsid -f ${pkgs.bash}/bin/bash -c '
      exec 9>"$1"; ${pkgs.util-linux}/bin/flock -n 9 || exit 0
      for _ in 1 2 3; do
        [ "$(${pkgs.systemd}/bin/loginctl show-session "$2" -p LockedHint --value)" = yes ] || exit 0
        # workaround = "native" makes pam_howdy ask for a password alongside the scan;
        # an input that stays open but empty keeps that prompt waiting (a closed one
        # makes howdy give up before the camera starts).
        if ${pkgs.pamtester}/bin/pamtester howdy-unlock "$3" authenticate < <(${pkgs.coreutils}/bin/sleep 10); then
          ${pkgs.systemd}/bin/loginctl unlock-session "$2"
          exit 0
        fi
      done
    ' _ "/run/user/$uid/howdy-background-unlock.lock" "$session" "$user" </dev/null >/dev/null 2>&1
    exit 0
  '';

  # PAM line placed right before pam_howdy: when the IR camera is missing, it jumps over
  # howdy so pam_unix asks for the password straight away (see the services below).
  howdyCameraCheck = service: {
    order = config.security.pam.services.${service}.rules.auth.howdy.order - 1;
    control = "[success=ignore default=1]";
    modulePath = "${pkgs.linux-pam}/lib/security/pam_exec.so";
    args = [
      "quiet"
      "${pkgs.coreutils}/bin/test"
      "-e"
      "/dev/${irCamera}"
    ];
  };
in
{
  # sudo visudo
  security.sudo.extraConfig = ''
    Defaults env_keep += "http_proxy https_proxy HTTP_PROXY HTTPS_PROXY ftp_proxy no_proxy"
  '';

  # `oomd`
  # https://search.nixos.org/options?channel=unstable&query=systemd.oomd
  # Kills the app that keeps the desktop stalled on memory. It acts on pressure (time
  # spent waiting for memory), so the 32 GB swapfile can't hold it back the way it did earlyoom.
  # Check what it watches with: oomctl
  systemd.oomd.settings.OOM.DefaultMemoryPressureDurationSec = "20s";
  # Watch the whole user session, as Fedora does. oomd honors ManagedOOMPreference set by
  # user units only when the watched cgroup belongs to the user: user@.service does,
  # user.slice (enableUserSlices) doesn't.
  systemd.services."user@".serviceConfig = {
    ManagedOOMMemoryPressure = "kill";
    ManagedOOMMemoryPressureLimit = "50%";
  };
  # Never pick the compositor: killing it ends the session.
  systemd.user.services.umbriel.serviceConfig.ManagedOOMPreference = "omit";

  # `earlyoom`
  # https://search.nixos.org/options?channel=unstable&query=services.earlyoom
  # Replaced by systemd-oomd above. It needs free RAM and free swap both below its
  # thresholds, and with a 32 GB swapfile that came long after the desktop froze.
  # services.earlyoom = {
  #   enable = true;

  #   # Thresholds (in % of free memory/swap)
  #   # These are quite aggressive (good for desktops) — adjust based on your RAM amount
  #   freeMemThreshold = 20; # Send SIGTERM when free RAM drops below 10%
  #   freeSwapThreshold = 20; # ...and free swap also below 10%

  #   # Harder kill thresholds (SIGKILL)
  #   freeMemKillThreshold = 10; # Force kill with SIGKILL below 5% free RAM
  #   freeSwapKillThreshold = 10; # Force kill with SIGKILL below 5% free swap

  #   # Extra command-line arguments (most important for desktop UX)
  #   extraArgs = [
  #     # "-g"                          # Kill entire process group (recommended for browsers/Electron)

  #     # Protect critical desktop processes (never kill these)
  #     "--avoid"
  #     "^(X|plasma.*|kwin|kde.*|gnome.*|Hyprland|sway|waybar|dbus|systemd|init|Xorg|ssh|pipewire|pulseaudio|wireplumber)$"

  #     # Prefer killing heavy memory hogs (common culprits)
  #     # "--prefer"
  #     # "^(electron|firefox|zen|chromium|brave|libreoffice|gimp|inkscape|discord|steam|qemu|virt-manager)$"
  #   ];

  #   # Optional but recommended
  #   enableNotifications = true; # Show desktop notification when something is killed
  #   enableDebugInfo = false; # Set to true only when troubleshooting
  #   reportInterval = 3600; # Print memory report to journal every 3600s (0 = disable)
  # };

  # `apparmor`
  # https://search.nixos.org/options?channel=unstable&query=apparmor
  services.dbus.apparmor = "enabled";
  security.apparmor = {
    enable = true; # Activate AppArmor MAC; requires reboot after initial enable

    enableCache = false; # Whether to enable caching of AppArmor policies in `/var/cache/apparmor/`.
    # Disable cache: profile contents contain Nix store paths,
    # so cached versions accumulate rapidly on each rebuild

    # Kill processes that violate AppArmor profile instead of just logging
    # This enforces strict security rather than permissive mode
    killUnconfinedConfinables = true;

    # Apply AppArmor profiles to all packages installed in the system closure
    # Automatically loads profiles from /nix/store for every package
    packages = [ pkgs.apparmor-profiles ];

  };

  # Enable sshd using
  # services.openssh = {
  #   enable = true;
  #   openFirewall = true;
  # };

  # polkit status
  security.polkit.enable = true;

  # howdy
  security.pam.howdy.enable = true;
  services.howdy = {
    enable = true;
    settings = {
      core = {
        # no_confirmation = true;
        # pam_howdy only asks for the password *alongside* the face scan when this is not
        # "off" (the NixOS default). "native" cancels the pending prompt on a face match;
        # "input" would fake an Enter via /dev/uinput, which the sandboxed polkit helper
        # can't reach.
        workaround = "native";
      };
      video.device_path = "/dev/${irCamera}";
    };
  };
  services.udev.extraRules = ''
    SUBSYSTEM=="video4linux", KERNEL=="video[0-9]*", PROGRAM="${isIrCamera} $devnode", SYMLINK+="${irCamera}"
  '';
  services.howdy.control = "sufficient";

  # Noctalia's lockscreen authenticates through the `login` service. With howdy in that
  # stack, a correct password waited for the camera, and a face scan blocked the
  # password field. Instead: the password is checked alone, and when it fails (Enter on
  # an empty field included) pam_exec starts the background face scan above and
  # returns at once, so you can type the password while the camera works.
  security.pam.services.login = {
    howdy.enable = false;
    rules.auth.howdy-background = {
      order = config.security.pam.services.login.rules.auth.unix.order + 10;
      control = "optional";
      modulePath = "${pkgs.linux-pam}/lib/security/pam_exec.so";
      args = [
        "quiet"
        "${howdyBackgroundUnlock}/bin/howdy-background-unlock"
      ];
    };
  };

  # Without the IR camera (unplugged, lid closed on a dock, …) pam_howdy still runs: with
  # workaround = "native" it opens a password prompt, the scan dies at once, howdy drops
  # that prompt and pam_unix opens a second one. Noctalia's polkit dialog rebuilds for it
  # and loses keyboard focus (typing only works after a click), and terminals get a
  # "not possible to open camera" error. So skip howdy when the camera isn't there.
  security.pam.services.polkit-1.rules.auth.howdy-camera-check = howdyCameraCheck "polkit-1";
  security.pam.services.sudo.rules.auth.howdy-camera-check = howdyCameraCheck "sudo";
  security.pam.services.su.rules.auth.howdy-camera-check = howdyCameraCheck "su";
  security.pam.services.systemd-run0.rules.auth.howdy-camera-check = howdyCameraCheck "systemd-run0";
  security.pam.services.swaylock.rules.auth.howdy-camera-check = howdyCameraCheck "swaylock";
  security.pam.services.vlock.rules.auth.howdy-camera-check = howdyCameraCheck "vlock";

  # Face-only service the background scan authenticates against.
  security.pam.services.howdy-unlock = {
    howdy.enable = true;
    unixAuth = false;
  };
  # On PATH so swayidle can start a scan after resume (umbriel/scripts/swayidle_runner.sh).
  environment.systemPackages = [ howdyBackgroundUnlock ];

  # polkit >= 127 runs the PAM stack for pkexec/polkit agents (Noctalia) in a sandboxed,
  # socket-activated `polkit-agent-helper@` unit with PrivateDevices + DevicePolicy=strict,
  # so howdy can't open the camera there ("not possible to open camera at configured path")
  # and the request fails before the password prompt. Let that unit reach the camera.
  systemd.services."polkit-agent-helper@".serviceConfig = {
    PrivateDevices = false;
    DeviceAllow = [ "char-video4linux rw" ];
    MemoryDenyWriteExecute = false; # howdy's python/dlib/opencv
  };
  # services.linux-enable-ir-emitter.enable = true;
}

{
  pkgs,
  config,
  lib,
  gpu,
  ...
}:
let
  # `gpu` comes from identity.nix (default "ampere").
  # The default boot has no NVIDIA driver loaded and the card sits in D3cold.
  # `dgpu <command>` loads it on demand, see `onDemand`.
  #   ampere: the "nvidia" boot entry keeps it loaded, for `nvidia-offload`. RTD3
  #     (finegrained) powers the dGPU off when idle.
  #   pascal: no RTD3, so a loaded driver keeps the dGPU awake (~5-10 W). There is no
  #     "nvidia" entry.
  pascal = gpu == "pascal";

  # First display controller of a PCI vendor, as "PCI:bus:dev:fn".
  busId =
    vendor:
    builtins.readFile (
      pkgs.runCommand "bus-id-${vendor}" { } ''
        ${pkgs.pciutils}/bin/lspci -d ${vendor}: | awk '/3D|VGA|Display/ { gsub(/\./, ":", $1); printf "PCI:%s", $1; exit }' > $out
      ''
    );

  nvidia =
    { config, ... }:
    {
      # Load nvidia driver for Xorg and Wayland
      services.xserver.videoDrivers = [ "nvidia" ];

      environment.systemPackages = [ config.hardware.nvidia.package.bin ];

      # Nvidia Graphics
      hardware.nvidia = {

        # Modesetting is required.
        modesetting.enable = true;

        # Nvidia power management. Experimental, and can cause sleep/suspend to fail.
        # Enable this if you have graphical corruption issues or application crashes after waking
        # up from sleep. This fixes it by saving the entire VRAM memory to /tmp/ instead
        # of just the bare essentials.
        powerManagement.enable = true;

        # Fine-grained power management. Turns off GPU when not in use.
        # Experimental and only works on modern Nvidia GPUs (Turing or newer).
        powerManagement.finegrained = true;

        # Use the NVidia open source kernel module (not to be confused with the
        # independent third-party "nouveau" open source driver).
        # Support is limited to the Turing and later architectures. Full list of
        # supported GPUs is at:
        # https://github.com/NVIDIA/open-gpu-kernel-modules#compatible-gpus
        # Only available from driver 515.43.04+
        open = true;

        # Enable the Nvidia settings menu,
        # accessible via `nvidia-settings`.
        nvidiaSettings = true;

        # Optionally, you may need to select the appropriate driver version for your specific GPU.
        package = config.boot.kernelPackages.nvidiaPackages.stable;

        prime = {
          offload = {
            enable = true;
            enableOffloadCmd = true;
          };
          # inherit nvidiaBusId intelBusId;

          # Auto-detect bus IDs (8086 = Intel, 10de = NVIDIA)
          intelBusId = busId "8086";
          nvidiaBusId = busId "10de";

        };
      };

      system.activationScripts.nvidia-bus-ids =
        let
          inherit (config.hardware.nvidia.prime) nvidiaBusId intelBusId;
        in
        ''
          echo "INFO: NVIDIA bus ID: ${nvidiaBusId}"
          echo "INFO: Intel iGPU bus ID: ${intelBusId}"
          echo "INFO: To use different bus IDs, set nvidiaBusId and intelBusId parameters"
          echo "INFO: Find your bus IDs by running: lspci | grep -E 'VGA|3D'"
        '';
    };

  # Default boot: load the driver only while a `dgpu <command>` runs (or the ScreenPad
  # is on), then unload it so the card drops back to D3cold.
  # Pascal support ended with the 580 branch; `stable` dropped it. It also has no GSP,
  # which the open module and its firmware need.
  nvidiaPkg =
    with config.boot.kernelPackages.nvidiaPackages;
    if pascal then legacy_580 else stable;
  onDemand = {
    boot.extraModulePackages = [ (if pascal then nvidiaPkg.mod else nvidiaPkg.open) ];
    hardware.firmware = lib.optional (!pascal) nvidiaPkg.firmware;
    # Only stops autoloading; dgpu@ below still loads them by name.
    boot.blacklistedKernelModules = [
      "nvidia"
      "nvidia_drm"
    ];

    # CUDA needs nvidia_uvm, the ScreenPad nvidia_drm. Both share the nvidia module, which
    # is only removed once neither uses it.
    systemd.services."dgpu@" = {
      description = "NVIDIA driver on demand (%i)";
      before = [ "sleep.target" ];
      path = [
        pkgs.kmod
        pkgs.nvidia-modprobe
        pkgs.procps
      ];
      scriptArgs = "%i";
      script = ''
        case $1 in
          cuda-on)
            modprobe nvidia_uvm
            nvidia-modprobe -c 255 -c 0
            nvidia-modprobe -u -c 0
            ;;
          cuda-off) modprobe -r nvidia_uvm || echo "still used by another program" ;;
        ''
        + lib.optionalString pascal ''
          screenpad-on)
            modprobe nvidia_drm modeset=1 fbdev=0
            udevadm settle
            ;;
          screenpad-off)
            echo 4 >/sys/class/backlight/asus_screenpad/bl_power
            pkill -x screenpad-copy || true
            modprobe -r -w 5000 nvidia_drm
            # nvidia_drm leaves this one loaded, which keeps the card awake.
            modprobe -r nvidia || echo "still used by a dgpu command"
            ;;
        ''
        + ''
        esac
      '';
      serviceConfig.Type = "oneshot";
    };
    # Start those units without a password.
    security.polkit.extraConfig = ''
      polkit.addRule(function (action, subject) {
        if (action.id == "org.freedesktop.systemd1.manage-units" &&
            action.lookup("unit").indexOf("dgpu@") == 0 &&
            action.lookup("verb") == "start" &&
            subject.local && subject.active && subject.isInGroup("video"))
          return polkit.Result.YES;
      });
    '';

    # dgpu python train.py, dgpu jupyter lab, dgpu nvidia-smi, ...
    environment.systemPackages = [
      (pkgs.writeShellScriptBin "dgpu" ''
        # Shared lock: only the last running dgpu gets it exclusively and unloads the driver.
        exec 9>"$XDG_RUNTIME_DIR/dgpu.lock"
        flock -s 9
        systemctl start dgpu@cuda-on || exit
        trap 'flock -n 9 && systemctl start dgpu@cuda-off' EXIT
        PATH=${nvidiaPkg.bin}/bin:$PATH LD_LIBRARY_PATH=${nvidiaPkg}/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH} "$@"
      '')
    ];
  };

  # ScreenPad of the ZenBook UX450FDX/UX480FD (the pascal laptop): an HDMI display on the
  # dGPU. Its own EDID has a wrong checksum and the driver rejects it, so load a corrected
  # copy (from the sister model UX580) and force the output on.
  # The touchpad key toggles it in umbriel (umbriel/scripts/toggle_screenpad.sh).
  screenPad = {
    hardware.display = {
      edid.packages = [
        (pkgs.runCommandLocal "screenpad-edid" { } ''
          install -Dm644 ${
            pkgs.fetchurl {
              url = "https://raw.githubusercontent.com/kan0p/asus-screenpad-linux/6b4469c4aafcb5204a1823ebf5fe5e951d28ab23/edid/ux580-tsb-fixed.bin";
              hash = "sha256-vnnFNV44XYc9lemlyxp+hmIt6zxaZddMMSx7VveWrlM=";
            }
          } $out/lib/firmware/edid/screenpad.bin
        '')
      ];
      outputs."HDMI-A-2" = {
        edid = "screenpad.bin";
        mode = "e";
      };
    };

    # Hide the card from every compositor: umbriel handing it an Intel buffer crashes
    # nvidia_drm (580) and freezes the desktop. Only screenpad-copy opens it.
    # RUN= also drops systemd's uaccess step, which would lock the video group out.
    services.udev.extraRules = ''
      SUBSYSTEM=="drm", KERNEL=="card[0-9]*", DRIVERS=="nvidia", ENV{ID_SEAT}="seat-screenpad", TAG-="seat", TAG-="master-of-seat", SYMLINK+="dri/screenpad", RUN="${pkgs.coreutils}/bin/chmod 660 $devnode"
    '';

    # Shows umbriel's virtual output on the panel, for toggle_screenpad.sh.
    environment.systemPackages = [
      (pkgs.runCommandCC "screenpad-copy"
        {
          nativeBuildInputs = with pkgs; [
            pkg-config
            wayland-scanner
          ];
          buildInputs = with pkgs; [
            libdrm
            wayland
          ];
        }
        ''
          for p in image-capture-source image-copy-capture foreign-toplevel-list; do
            xml=${pkgs.wayland-protocols}/share/wayland-protocols/staging/ext-$p/ext-$p-v1.xml
            wayland-scanner client-header $xml ext-$p-v1.h
            wayland-scanner private-code $xml ext-$p-v1.c
          done
          mkdir -p $out/bin
          $CC -std=gnu17 -O2 -Wall -D_GNU_SOURCE -I. ${./screenpad-copy.c} *.c \
            $(pkg-config --cflags --libs wayland-client libdrm) -o $out/bin/screenpad-copy
        ''
      )
    ];

    # The loaded driver may not survive suspend.
    systemd.targets.sleep.wants = [ "dgpu@screenpad-off.service" ];
  };
in
{
  imports = [
    # Not in the "nvidia" entry, which loads the driver itself.
    { config = lib.mkIf (pascal || config.specialisation != { }) onDemand; }
  ]
  ++ lib.optional pascal screenPad;

  assertions = [
    {
      assertion = lib.elem gpu [ "ampere" "pascal" ];
      message = "identity.nix: gpu must be \"ampere\" or \"pascal\", got \"${gpu}\".";
    }
  ];

  specialisation = lib.mkIf (!pascal) {
    nvidia.configuration = {
      imports = [ nvidia ];
      system.nixos.tags = [ "nvidia" ];
      # nh reads this, so `nh os switch` from the nvidia boot stays on it.
      # Without it nh switches to the base config, which drops nvidia-smi and
      # nvidia-suspend.service while the driver stays loaded, so suspend fails.
      environment.etc.specialisation.text = "nvidia";
    };
  };

  # legacy_580 doesn't build on Linux 7.4 yet. Drop once nixpkgs patches it.
  boot.kernelPackages = lib.mkIf pascal (lib.mkForce pkgs.linuxPackages_7_3);

  # Intel iGPU drives the desktop
  services.xserver.videoDrivers = lib.mkBefore [
    "modesetting" # example for Intel iGPU; use "amdgpu" here instead if your iGPU is AMD
  ];

  # Intel Graphics
  hardware.intel-gpu-tools.enable = true;
  hardware.graphics = {
    enable = true;
    extraPackages = with pkgs; [
      # Required for modern Intel GPUs (Xe iGPU and ARC)
      intel-media-driver # VA-API (iHD) userspace
      vpl-gpu-rt # oneVPL (QSV) runtime
      intel-vaapi-driver # For older processors. LIBVA_DRIVER_NAME=i965

      # Optional (compute / tooling):
      intel-compute-runtime # OpenCL (NEO) + Level Zero for Arc/Xe
      # NOTE: 'intel-ocl' also exists as a legacy package; not recommended for Arc/Xe.
      # libvdpau-va-gl       # Only if you must run VDPAU-only apps
    ];
  };

  environment.sessionVariables = {
    LIBVA_DRIVER_NAME = "iHD"; # Prefer the modern iHD backend
    __EGL_VENDOR_LIBRARY_FILENAMES = "/run/opengl-driver/share/glvnd/egl_vendor.d/50_mesa.json"; # prevent unnecessary processes under nvidia-smi
    # VDPAU_DRIVER = "va_gl";      # Only if using libvdpau-va-gl
  };

  # May help if FFmpeg/VAAPI/QSV init fails (esp. on Arc with i915):
  hardware.enableRedistributableFirmware = true;
  boot.kernelParams = [ "i915.enable_guc=3" ];

  # May help services that have trouble accessing /dev/dri (e.g., jellyfin/plex):
  # users.users.<service>.extraGroups = [ "video" "render" ];

  # warnings =
  #   let
  #     inherit (config.hardware.nvidia.prime) nvidiaBusId intelBusId;
  #   in
  #   [
  #     "Using NVIDIA bus ID: ${nvidiaBusId}"
  #     "Using Intel iGPU bus ID: ${intelBusId}"
  #     "To use different bus IDs, set nvidiaBusId and intelBusId parameters"
  #     "Find your bus IDs by running: lspci | grep -E 'VGA|3D'"
  #   ];

  # Keep the desktop off the dGPU; it stays for CUDA, the ScreenPad and `nvidia-offload`.
  # mutter (GNOME) opens every DRM card and, with only Mesa EGL visible (see
  # __EGL_VENDOR_LIBRARY_FILENAMES above), segfaults on the NVIDIA one. This tag
  # makes mutter skip it. niri/Hyprland/umbriel already render on the iGPU only.
  services.udev.extraRules = ''
    SUBSYSTEM=="drm", KERNEL=="card[0-9]*", DRIVERS=="nvidia", TAG+="mutter-device-ignore"
    SUBSYSTEM=="drm", KERNEL=="card[0-9]*", DRIVERS=="i915", TAG+="mutter-device-preferred-primary"

    # The dGPU's HDMI audio function has no port behind it (HDMI is on the iGPU).
    # It kept failing to wake from D3cold every ~2 s, each try flooding PCIe AER
    # errors that stalled input (the pointer froze mid-move). Drop the function.
    ACTION=="add", SUBSYSTEM=="pci", ATTR{vendor}=="0x10de", ATTR{class}=="0x040300", ATTR{remove}="1"

    # No driver binds the dGPU on the default boot; runtime-suspend it.
    ACTION=="add", SUBSYSTEM=="pci", ATTR{vendor}=="0x10de", ATTR{class}=="0x030[02]00", TEST=="power/control", ATTR{power/control}="auto"
  '';

  # Default boot: keep nouveau off the dGPU (the udev rule above lets it
  # drop to D3cold with no driver bound).
  boot.blacklistedKernelModules = [ "nouveau" ];
}

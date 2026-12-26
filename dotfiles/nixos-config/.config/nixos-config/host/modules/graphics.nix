{
  pkgs,
  config,
  lib,
  gpu,
  ...
}:
let
  # `gpu` comes from identity.nix (default "ampere"). It picks the driver
  # options below; the boot layout is the same for both.
  # The default boot has no NVIDIA driver and the card sits in D3cold.
  # The "nvidia" boot entry loads it for CUDA / `nvidia-offload`.
  #   ampere: RTD3 (finegrained) powers the dGPU off when idle.
  #   pascal: no RTD3, so a loaded driver keeps the dGPU awake (~5-10 W).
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

      # legacy_580 doesn't build on Linux 7.4 yet. Drop once nixpkgs patches it.
      boot.kernelPackages = lib.mkIf pascal (lib.mkForce pkgs.linuxPackages_7_3);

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
        # Pascal has no RTD3, so it stays on whenever the driver is loaded.
        powerManagement.finegrained = !pascal;

        # Use the NVidia open source kernel module (not to be confused with the
        # independent third-party "nouveau" open source driver).
        # Support is limited to the Turing and later architectures. Full list of
        # supported GPUs is at:
        # https://github.com/NVIDIA/open-gpu-kernel-modules#compatible-gpus
        # Only available from driver 515.43.04+
        # Pascal has no GSP, so the open module fails to probe it.
        open = !pascal;

        # Enable the Nvidia settings menu,
        # accessible via `nvidia-settings`.
        nvidiaSettings = true;

        # Optionally, you may need to select the appropriate driver version for your specific GPU.
        # Pascal support ended with the 580 branch; `stable` dropped it.
        package =
          if pascal then
            config.boot.kernelPackages.nvidiaPackages.legacy_580
          else
            config.boot.kernelPackages.nvidiaPackages.stable;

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
in
{
  assertions = [
    {
      assertion = lib.elem gpu [ "ampere" "pascal" ];
      message = "identity.nix: gpu must be \"ampere\" or \"pascal\", got \"${gpu}\".";
    }
  ];

  specialisation = {
    nvidia.configuration = {
      imports = [ nvidia ];
      system.nixos.tags = [ "nvidia" ];
      # nh reads this, so `nh os switch` from the nvidia boot stays on it.
      # Without it nh switches to the base config, which drops nvidia-smi and
      # nvidia-suspend.service while the driver stays loaded, so suspend fails.
      environment.etc.specialisation.text = "nvidia";
    };
  };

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

  # Keep the desktop off the dGPU; it stays for CUDA and `nvidia-offload`.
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

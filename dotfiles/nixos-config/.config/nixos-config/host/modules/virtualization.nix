# Host side of the Windows 11 VM: libvirt, its network and the disk folder.
# The VM itself is created by `win11-bootstrap`, from home-manager/modules/windows-vm.nix,
# which also has the setup steps.
{
  lib,
  pkgs,
  username,
  ...
}:
{
  # Nothing starts at boot. libvirtd.socket starts libvirtd on the first virsh,
  # WinApps or virt-manager call, and libvirtd exits after 120 s idle with no VM
  # running. libvirt-guests and the default network start along with it, so
  # Windows still gets shut down cleanly when the host powers off.
  systemd.services.libvirtd.wantedBy = lib.mkForce [ ];
  systemd.services.libvirt-guests.wantedBy = lib.mkForce [ "libvirtd.service" ];

  # winapps-setup checks for groups named exactly `libvirt` and `kvm`. NixOS calls the
  # libvirt group `libvirtd` (users.nix), so `libvirt` is an empty stand-in for that check.
  # /dev/kvm is already open to all users; `kvm` is its real group.
  users.groups.libvirt = { };
  users.users.${username}.extraGroups = [
    "libvirt"
    "kvm"
  ];

  # Windows 11 on KVM/libvirt, with its apps shown as Linux windows through WinApps.
  virtualisation.libvirtd = {
    enable = true;
    # Leave VMs off at boot and shut them down cleanly with the host.
    onBoot = "ignore";
    onShutdown = "shutdown";
    qemu = {
      # x86_64 only; smaller than the full pkgs.qemu.
      package = pkgs.qemu_kvm;
      # Software TPM 2.0, which Windows 11 requires.
      swtpm.enable = true;
    };
  };

  virtualisation.spiceUSBRedirection.enable = true;
  programs.virt-manager.enable = true;

  # The nftables firewall blocks DHCP and DNS on libvirt's NAT bridge unless it is trusted.
  networking.firewall.trustedInterfaces = [ "virbr0" ];

  # NixOS installs libvirt's default NAT network but doesn't start it. Runs when libvirtd starts.
  systemd.services.libvirt-default-net = {
    after = [ "libvirtd.service" ];
    requires = [ "libvirtd.service" ];
    wantedBy = [ "libvirtd.service" ];
    path = [ pkgs.libvirt ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      virsh net-autostart default
      virsh net-start default || true # fails if it's already running
    '';
  };

  # No Btrfs copy-on-write for VM disks: it fragments them badly. Applies to files created afterwards.
  systemd.tmpfiles.rules = [
    "d /var/lib/libvirt/images 0711 root root - -"
    "h /var/lib/libvirt/images - - - - +C"
  ];
}

{
  imports = [
    ./packages.nix
    ./plexo.nix
    ./google-drive.nix
    ./nautilus
    ./themes.nix
    ./desktop-entries.nix
    ./spicetify.nix
    ./gnome-extensions.nix
    ./gnome-circle.nix
    ./comsol.nix
    ./matlab.nix
    ./mathematica.nix
    ./claude.nix
    ./meet-mic.nix
    ./windows-vm.nix # win11-bootstrap + WinApps (host side: host/modules/virtualization.nix)
  ];
}

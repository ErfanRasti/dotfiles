{ username, ... }: {
  users.users.${username} = {
    isNormalUser = true;
    extraGroups = [
      "wheel"
      "networkmanager"
      "audio"
      "video"
      "libvirtd"
    ];
    # packages = with pkgs; [
    #   tree
    # ];
    initialPassword = "CHANGEME";
  };
}

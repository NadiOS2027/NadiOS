{ lib, ... }:
{
  system.stateVersion = "25.05";

  nadi = {
    enable = true;
    greeter.enable = false;
    sysd = {
      enable = true;
      offline = true;
      flakeRef = "/etc/nadi#nadi-sysd-test";
      allowWheelWithoutPassword = true;
    };
  };

  users.users.nadi = {
    isNormalUser = true;
    extraGroups = [ "wheel" "video" "input" "seat" "networkmanager" ];
    initialPassword = "nadi";
  };

  nix.settings = {
    sandbox = false;
    substituters = lib.mkForce [ ];
    hashed-mirrors = null;
    connect-timeout = 1;
    experimental-features = [ "nix-command" "flakes" ];
  };

  system.switch.enable = true;
  documentation.enable = false;
  system.configurationRevision = lib.mkForce null;
  boot.loader.grub.enable = lib.mkForce false;
}

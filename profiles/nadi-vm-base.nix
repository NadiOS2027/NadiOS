{ lib, ... }:
{
  networking.hostName = lib.mkDefault "nadi-vm";
  system.stateVersion = "25.05";

  nadi = {
    enable = true;
    greeter = {
      enable = true;
      mode = lib.mkDefault "session-lock";
      defaultUser = "nadi";
    };
    sysd = {
      enable = true;
      offline = true;
      flakeRef = "/etc/nadi#nadi-vm";
      allowWheelWithoutPassword = true;
    };
  };

  users.users.nadi = {
    isNormalUser = true;
    extraGroups = [ "wheel" "video" "input" "seat" "networkmanager" ];
    initialPassword = "nadi";
  };

  services.qemuGuest.enable = true;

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

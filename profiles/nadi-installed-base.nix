{ lib, ... }:

{
  system.stateVersion = "25.05";

  nadi = {
    enable = true;
    sysd = {
      enable = true;
      flakeRef = lib.mkDefault "/etc/nadi#nadi";
      offline = lib.mkDefault false;
    };
    oobe.enable = true;
  };

  networking.hostName = lib.mkDefault "nadi";

  boot.loader.systemd-boot = {
    enable = lib.mkDefault true;
    configurationLimit = lib.mkDefault 12;
  };
  boot.loader.efi.canTouchEfiVariables = lib.mkDefault true;
}

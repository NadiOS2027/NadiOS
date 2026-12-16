{ config, lib, options, ... }:

let
  cfg = config.nadi.hardware.nvidia;
in
{
  options.nadi.hardware.nvidia = {
    enable = lib.mkEnableOption "NVIDIA proprietary/open DRM KMS driver profile";
    open = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Use NVIDIA open kernel modules (recommended for RTX 20xx–50xx series)";
    };
  };

  config = lib.mkIf config.nadi.enable {
    nixpkgs.config = lib.mkIf (!options.nixpkgs.pkgs.isDefined && cfg.enable) {
      allowUnfree = lib.mkDefault true;
    };
    hardware.graphics.enable = true;

    services.xserver.videoDrivers = lib.mkIf cfg.enable [ "nvidia" ];
    hardware.nvidia = lib.mkIf cfg.enable {
      package = lib.mkDefault config.boot.kernelPackages.nvidiaPackages.stable;
      modesetting.enable = true;
      open = lib.mkDefault cfg.open;
      powerManagement.enable = lib.mkDefault true;
      nvidiaSettings = true;
    };
  };
}

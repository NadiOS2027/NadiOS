{ veyra, nadiSysd ? null, nadiSetup ? null, nadiBuildDate ? null }:
{ config, lib, ... }:

{
  imports = [
    veyra.nixosModules.veyra
    ./identity.nix
    ./managed-state.nix
    ./desktop-veyra.nix
    ./greeter.nix
    ./oobe.nix
    ./graphics.nix
    ./hardware-common.nix
    ./audio-pipewire.nix
    ./i18n-ime.nix
    ./cursors.nix
    ./portals.nix
    ./flatpak.nix
    ./linyaps.nix
    ./ota.nix
    ./sysd.nix
  ];

  options.nadi.enable = lib.mkEnableOption "Nadi OS system profile (Veyra Desktop + NixOS integration)";

  config = lib.mkIf config.nadi.enable {
    _module.args.nadiSysdPkg = nadiSysd;
    _module.args.nadiSetupPkg = nadiSetup;
    _module.args.nadiBuildDate = nadiBuildDate;
    nix.settings.experimental-features = lib.mkDefault [ "nix-command" "flakes" ];
  };
}

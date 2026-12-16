{ config, lib, ... }:

let
  cfg = config.nadi.ota;
in
{
  options.nadi.ota = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Nadi OS declarative OTA updates and Nix binary cache settings";
    };

    repoOwner = lib.mkOption {
      type = lib.types.str;
      default = "NadiOS2027";
      description = "GitHub organization or owner hosting the upstream Nadi OS flake repository";
    };

    repoName = lib.mkOption {
      type = lib.types.str;
      default = "NadiOS";
      description = "GitHub repository name hosting the upstream Nadi OS flake";
    };

    channel = lib.mkOption {
      type = lib.types.enum [ "stable" "main" "local" ];
      default = "stable";
      description = "Active OTA update channel (stable releases, rolling main branch, or offline local sources)";
    };

    extraSubstituters = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "https://nadios.cachix.org" ];
      description = "Additional Nix binary substituters configured for Nadi OS and Veyra";
    };

    extraTrustedPublicKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "nadios.cachix.org-1:eCTV3wz0gKzJ8rsEp0Hd6UvzoBgi05co8cG5Hq0xB8o="
      ];
      description = "Trusted public keys for the configured Nadi OS extra substituters";
    };
  };

  config = lib.mkIf (config.nadi.enable && cfg.enable) {
    nix.settings.extra-substituters = cfg.extraSubstituters;
    nix.settings.extra-trusted-public-keys = cfg.extraTrustedPublicKeys;
  };
}

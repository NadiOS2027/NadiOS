{ config, lib, nadiBuildDate ? null, ... }:

let
  buildDate =
    if config.nadi.buildDate != null && config.nadi.buildDate != ""
    then config.nadi.buildDate
    else config.system.nixos.version;
in
{
  options.nadi.buildDate = lib.mkOption {
    type = lib.types.nullOr lib.types.str;
    default = nadiBuildDate;
    description = "Build date string written to /etc/os-release VERSION/VERSION_ID/BUILD_ID";
  };

  config = lib.mkIf config.nadi.enable {
    system.nixos.distroId = lib.mkDefault "nadios";
    system.nixos.distroName = lib.mkDefault "Nadi OS";
    system.nixos.vendorId = lib.mkDefault "nadios";
    system.nixos.vendorName = lib.mkDefault "Nadi OS";
    system.nixos.versionSuffix = lib.mkDefault ".${builtins.replaceStrings [ "." ] [ "" ] buildDate}";
    system.nixos.revision = lib.mkDefault "nadi";

    services.getty.greetingLine = lib.mkOverride 90 "<<< Welcome to Nadi OS ${buildDate} (\\m) - \\l >>>";
    services.getty.helpLine = lib.mkOverride 90 "";

    # Authoritative distribution identity expected by veyra-apps & veyra-shell (AGENTS.md §4)
    environment.etc."os-release".text = lib.mkForce ''
      NAME="Nadi OS"
      ID=nadios
      ID_LIKE=nixos
      PRETTY_NAME="Nadi OS"
      LOGO=nadios
      VERSION="${buildDate}"
      VERSION_ID="${buildDate}"
      BUILD_ID="${buildDate}"
    '';

    environment.etc."lsb-release".text = lib.mkForce ''
      DISTRIB_ID=nadios
      DISTRIB_RELEASE="${buildDate}"
      DISTRIB_CODENAME=nadi
      DISTRIB_DESCRIPTION="Nadi OS ${buildDate}"
      LSB_VERSION="${buildDate}"
    '';

    environment.etc."xdg/fastfetch/config.jsonc".text = lib.mkDefault (builtins.toJSON {
      "$schema" = "https://github.com/fastfetch-cli/fastfetch/raw/dev/doc/json_schema.json";
      logo = {
        type = "file";
        source = "${../brand/logo/nadi-os-ascii.txt}";
        padding = {
          top = 1;
          left = 2;
          right = 3;
        };
        color = {
          "1" = "38;2;88;124;255";
        };
      };
      display = {
        color = {
          keys = "38;2;137;180;250";
          title = "38;2;137;180;250";
        };
      };
      modules = [
        "title"
        "separator"
        "os"
        "host"
        "kernel"
        "uptime"
        "packages"
        "shell"
        "display"
        "de"
        "wm"
        "wmtheme"
        "theme"
        "icons"
        "font"
        "cursor"
        "terminal"
        "terminalfont"
        "cpu"
        "gpu"
        "memory"
        "swap"
        "disk"
        "localip"
        "battery"
        "poweradapter"
        "locale"
        "break"
        "colors"
      ];
    });
  };
}

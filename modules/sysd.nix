{ config, lib, pkgs, nadiSysdPkg ? null, ... }:

let
  cfg = config.nadi.sysd;
  dbusPolicyPkg = pkgs.writeTextDir "share/dbus-1/system.d/org.nadios.System1.conf" ''
    <!DOCTYPE busconfig PUBLIC
      "-//freedesktop//DTD D-BUS Bus Configuration 1.0//EN"
      "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
    <busconfig>
      <policy user="root">
        <allow own="org.nadios.System1"/>
        <allow send_destination="org.nadios.System1"/>
      </policy>
      <policy context="default">
        <allow send_destination="org.nadios.System1"/>
      </policy>
    </busconfig>
  '';

  polkitPolicyPkg = pkgs.writeTextDir "share/polkit-1/actions/org.nadios.system.policy" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE policyconfig PUBLIC
      "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
      "http://www.freedesktop.org/standards/polkit/1/policyconfig.dtd">
    <policyconfig>
      <vendor>Nadi OS</vendor>
      <action id="org.nadios.system.manage">
        <description>Modify Nadi OS declarative system configuration</description>
        <message>Authentication is required to modify system configuration and rebuild NixOS.</message>
        <defaults>
          <allow_any>auth_admin</allow_any>
          <allow_inactive>auth_admin</allow_inactive>
          <allow_active>auth_admin_keep</allow_active>
        </defaults>
      </action>
      <action id="org.nadios.system.rollback">
        <description>Roll back Nadi OS to another NixOS generation</description>
        <message>Authentication is required to switch NixOS system generations.</message>
        <defaults>
          <allow_any>auth_admin</allow_any>
          <allow_inactive>auth_admin</allow_inactive>
          <allow_active>auth_admin_keep</allow_active>
        </defaults>
      </action>
    </policyconfig>
  '';
in
{
  options.nadi.sysd = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable nadi-sysd (org.nadios.System1) OS core daemon and Polkit integration";
    };

    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = nadiSysdPkg;
      description = "Package providing nadi-sysd and nadi-ctl binaries";
    };

    stateFile = lib.mkOption {
      type = lib.types.str;
      default = "/etc/nadi/state.json";
      description = "Structured JSON state file managed by nadi-sysd";
    };

    customNixFile = lib.mkOption {
      type = lib.types.str;
      default = "/etc/nadi/custom.nix";
      description = "User-authored custom.nix file scanned for explicit overrides";
    };

    flakeRef = lib.mkOption {
      type = lib.types.str;
      default = "/etc/nadi#${config.networking.hostName}";
      description = "NixOS flake target passed to nixos-rebuild";
    };

    offline = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Pass --offline to nixos-rebuild invocations";
    };

    allowWheelWithoutPassword = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Permit members of wheel to authorize org.nadios.system.* via Polkit without prompt";
    };
  };

  config = lib.mkIf (config.nadi.enable && cfg.enable && cfg.package != null) {
    environment.systemPackages = [
      cfg.package
      polkitPolicyPkg
    ];

    services.dbus.packages = [ dbusPolicyPkg ];

    security.polkit.extraConfig = lib.mkIf cfg.allowWheelWithoutPassword ''
      polkit.addRule(function(action, subject) {
        if ((action.id == "org.nadios.system.manage" || action.id == "org.nadios.system.rollback" || action.id == "org.freedesktop.timedate1.set-timezone") &&
            subject.isInGroup("wheel")) {
          return polkit.Result.YES;
        }
      });
    '';

    systemd.services.nadi-sysd = {
      description = "Nadi OS System Configuration Daemon (org.nadios.System1)";
      wantedBy = [ "multi-user.target" ];
      after = [ "dbus.service" "polkit.service" ];
      wants = [ "dbus.service" "polkit.service" ];
      path = with pkgs; [
        nixos-rebuild
        nix
        systemd
        coreutils
        gnugrep
        git
        curl
      ];
      serviceConfig = {
        Type = "dbus";
        BusName = "org.nadios.System1";
        ExecStart = lib.concatStringsSep " " (
          [
            "${cfg.package}/bin/nadi-sysd"
            "--state-file"
            (lib.escapeShellArg cfg.stateFile)
            "--custom-nix"
            (lib.escapeShellArg cfg.customNixFile)
            "--flake-ref"
            (lib.escapeShellArg cfg.flakeRef)
            "--ota-repo"
            (lib.escapeShellArg "${config.nadi.ota.repoOwner}/${config.nadi.ota.repoName}")
          ]
          ++ lib.optional cfg.offline "--offline"
        );
        Restart = "on-failure";
        RestartSec = "2s";
      };
    };
  };
}

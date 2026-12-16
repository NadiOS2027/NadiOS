{ config, lib, pkgs, nadiSetupPkg ? null, ... }:

let
  cfg = config.nadi.oobe;
  oobePolicyPkg = pkgs.writeTextDir "share/polkit-1/actions/org.nadios.oobe.policy" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <!DOCTYPE policyconfig PUBLIC
      "-//freedesktop//DTD PolicyKit Policy Configuration 1.0//EN"
      "http://www.freedesktop.org/standards/polkit/1/policyconfig.dtd">
    <policyconfig>
      <vendor>Nadi OS</vendor>
      <action id="org.nadios.oobe.apply">
        <description>Complete Nadi OS first-boot setup</description>
        <message>Authentication is required to apply first-boot Nadi OS setup.</message>
        <defaults>
          <allow_any>auth_admin</allow_any>
          <allow_inactive>auth_admin</allow_inactive>
          <allow_active>auth_admin_keep</allow_active>
        </defaults>
        <annotate key="org.freedesktop.policykit.exec.path">/run/current-system/sw/bin/nadi-oobe-apply</annotate>
        <annotate key="org.freedesktop.policykit.exec.allow_gui">true</annotate>
      </action>
      <action id="org.nadios.installer.install">
        <description>Install Nadi OS to disk</description>
        <message>Authentication is required to partition and install Nadi OS.</message>
        <defaults>
          <allow_any>auth_admin</allow_any>
          <allow_inactive>auth_admin</allow_inactive>
          <allow_active>auth_admin_keep</allow_active>
        </defaults>
        <annotate key="org.freedesktop.policykit.exec.path">/run/current-system/sw/bin/nadi-install-backend</annotate>
        <annotate key="org.freedesktop.policykit.exec.allow_gui">true</annotate>
      </action>
    </policyconfig>
  '';
in
{
  options.nadi.oobe = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Nadi OS first-boot OOBE wizard and guided setup helpers";
    };

    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default = nadiSetupPkg;
      description = "Package providing nadi-installer, nadi-oobe, and root setup backends";
    };
  };

  config = lib.mkIf (config.nadi.enable && cfg.enable && cfg.package != null) {
    security.polkit.enable = true;
    security.polkit.enablePkexecWrapper = true;

    environment.systemPackages = [
      cfg.package
      oobePolicyPkg
    ];

    systemd.tmpfiles.rules = [
      "d /var/lib/nadi 0755 root root -"
    ];

    users.users = lib.mkIf (config.nadi.greeter.enable && (config.nadi.greeter.mode == "greetd-handoff" || config.nadi.greeter.defaultUser == null)) {
      greeter.extraGroups = [ "networkmanager" ];
    };

    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        var prog = action.lookup("program") || "";
        var isOobeAction = (action.id == "org.nadios.oobe.apply") ||
          (action.id == "org.freedesktop.policykit.exec" && prog.indexOf("nadi-oobe-apply") >= 0) ||
          (action.id.indexOf("org.freedesktop.NetworkManager.") == 0);
        if (subject.user == "greeter" && isOobeAction) {
          try {
            polkit.spawn(["${pkgs.coreutils}/bin/test", "-e", "/var/lib/nadi/oobe-pending"]);
            return polkit.Result.YES;
          } catch (e) {
            return polkit.Result.NOT_HANDLED;
          }
        }
      });
    '';
  };
}

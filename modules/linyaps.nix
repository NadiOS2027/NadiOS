{ config, lib, ... }:

let
  cfg = config.nadi.linyaps;
in
{
  options.nadi.linyaps.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable Linyaps (Linglong) sandboxed GUI application ecosystem alongside Flatpak";
  };

  config = lib.mkIf (config.nadi.enable && cfg.enable) {
    services.linyaps.enable = true;

    # Match Flatpak's Polkit UX for local active wheel users so Linyaps installs,
    # updates, and removals do not hit ll-package-manager's ~25s Polkit D-Bus timeout.
    security.polkit.extraConfig = ''
      polkit.addRule(function(action, subject) {
        if ((action.id == "org.deepin.linglong.PackageManager1.install" ||
             action.id == "org.deepin.linglong.PackageManager1.update" ||
             action.id == "org.deepin.linglong.PackageManager1.uninstall" ||
             action.id == "org.deepin.linglong.PackageManager1.install-from-file" ||
             action.id == "org.deepin.linglong.PackageManager1.prune" ||
             action.id == "org.deepin.linglong.PackageManager1.set-configuration") &&
            subject.active == true && subject.local == true &&
            subject.isInGroup("wheel")) {
          return polkit.Result.YES;
        }
      });
    '';

    # Upstream Linyaps defaults LINGLONG_CONNECT_TIMEOUT to 5s, causing frequent
    # [code 3001] timeouts against mirror-repo-linglong.deepin.com.
    systemd.services."org.deepin.linglong.PackageManager" = {
      overrideStrategy = "asDropin";
      serviceConfig.Environment = [ "LINGLONG_CONNECT_TIMEOUT=30" ];
    };
    environment.sessionVariables.LINGLONG_CONNECT_TIMEOUT = "30";
  };
}
